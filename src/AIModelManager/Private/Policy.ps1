function Read-ManagerJson($Text, $Schema) {
    $options = [System.Text.Json.JsonDocumentOptions]::new()
    $options.AllowDuplicateProperties = $false
    $document = [System.Text.Json.JsonDocument]::Parse([string]$Text, $options)
    $document.Dispose()
    if ($Schema -and !(Test-Json -Json $Text -SchemaFile "$script:Repository/schemas/$Schema.schema.json" -ErrorAction Stop)) {
        throw 'JSON schema validation failed.'
    }
    ConvertFrom-Json -InputObject $Text -AsHashtable -DateKind String -NoEnumerate
}

function Get-AIModelPolicy($Path, $Root, $Apply) {
    if (!$Path) {
        $Path = if (Test-Path -LiteralPath "$Root/policy.json") {
            "$Root/policy.json"
        } else {
            "$script:Repository/policy.json"
        }
    }
    $problem = 'Check policy location and JSON syntax. Duplicate properties are invalid.'
    try {
        $raw = Get-Content -LiteralPath $Path -Raw -ErrorAction Stop
        $data = Read-ManagerJson $raw
        if (!$data.Contains('schemaVersion') -or $data.schemaVersion -eq 1) {
            $problem = 'Legacy policy. Copy candidates into a version 2 policy before applying.'
            if ($Apply) {
                throw 'Legacy policy'
            }
            Write-Warning 'Legacy policy. Migrate to schema version 2 before applying.'
            $defaults = Read-ManagerJson (Get-Content "$script:Repository/policy.json" -Raw)
            $defaults.candidates = $data.candidates
            $raw = ConvertTo-Json $defaults -Depth 12
        }
        $problem = 'Policy violates schema v2. Check selection thresholds, provider, effort and Boolean approved fields.'
        $policy = Read-ManagerJson $raw policy
        $problem = 'Category weights must name every suite category and total 100.'
        $weights = $policy.selection.categoryWeights
        $categories = @((Get-QualificationSuite).Tasks.Values.Category | Sort-Object -Unique -CaseSensitive)
        if (($weights.Values | Measure-Object -Sum).Sum -ne 100 -or (Compare-Object $categories @($weights.Keys) -CaseSensitive)) {
            throw 'Invalid category weights'
        }
        $seen = @{}
        $labels = @{}
        $position = 0
        foreach ($candidate in $policy.candidates) {
            $problem = "Invalid candidates[$position]. Check for duplicate pairs, duplicate or missing Antigravity label, or unsupported Claude effort."
            $position++
            $id = Get-CandidateId $candidate
            if ($seen.ContainsKey($id)) {
                throw 'Duplicate candidate'
            }
            $seen[$id] = $true
            if ($candidate.provider -eq 'Antigravity') {
                if (!$candidate['label'] -or $labels.ContainsKey($candidate.label)) {
                    throw 'Missing or duplicate label'
                }
                $labels[$candidate.label] = $true
            }
            if ($candidate.provider -eq 'Claude' -and $candidate.effort -eq 'max') {
                throw 'Unsupported persistent effort'
            }
        }
        $policy
    }
    catch {
        Write-ManagerFailure 2 $problem
    }
}

function Get-CandidateId($Candidate) {
    "$($Candidate.provider)/$($Candidate.model)/$($Candidate.effort)"
}

function Write-ManagerFailure([int]$Code, [string]$Message) {
    $failure = [InvalidOperationException]::new($Message)
    $failure.Data['ManagerExitCode'] = $Code
    throw $failure
}
