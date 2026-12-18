function Request-CatalogPage($Page, $Key, $Timeout) {
    $handler = [Net.Http.HttpClientHandler]::new()
    $handler.AllowAutoRedirect = $false
    $client = [Net.Http.HttpClient]::new($handler)
    try {
        $client.MaxResponseContentBufferSize = 8MB
        $client.Timeout = [timespan]::FromSeconds($Timeout)
        $client.DefaultRequestHeaders.Add('x-api-key', [string]$Key)
        $uri = "https://artificialanalysis.ai/api/v2/language/models/free?page=$Page"
        $response = $client.GetAsync($uri).GetAwaiter().GetResult()
        try {
            if (!$response.IsSuccessStatusCode) {
                throw [Microsoft.PowerShell.Commands.HttpResponseException]::new('Catalog request rejected.', $response)
            }
            $json = $response.Content.ReadAsStringAsync().GetAwaiter().GetResult()
            ConvertFrom-Json -InputObject $json -DateKind String -Depth 40 -ErrorAction Stop
        }
        finally {
            $response.Dispose()
        }
    }
    finally {
        $client.Dispose()
    }
}

function Get-CatalogPage($Page, $Key, $Deadline) {
    for ($attempt = 1; $attempt -le 3; $attempt++) {
        $seconds = [math]::Floor(($Deadline - [datetime]::UtcNow).TotalSeconds)
        if ($seconds -lt 1) {
            throw 'Catalog deadline reached.'
        }
        $timeout = [math]::Min(30.0, $seconds)
        try {
            $pageResult = Request-CatalogPage $Page $Key $timeout
            if ([datetime]::UtcNow -gt $Deadline) {
                throw 'Deadline reached.'
            }
            return $pageResult
        }
        catch {
            $failure = $_.Exception.GetBaseException()
            if ($failure -isnot [Net.Http.HttpRequestException] -and $failure -isnot [TimeoutException] -and $failure -isnot [OperationCanceledException] -and $_.Exception -isnot [Microsoft.PowerShell.Commands.HttpResponseException]) {
                throw 'Permanent catalog request failure.'
            }
            if ($failure -is [Net.Http.HttpRequestException] -and $failure.HttpRequestError -in 'ConfigurationLimitExceeded', 'SecureConnectionError', 'UserAuthenticationError') {
                throw 'Permanent catalog transport failure.'
            }
            $delay = [math]::Pow(2, $attempt)
            if ($_.Exception -is [Microsoft.PowerShell.Commands.HttpResponseException]) {
                $response = $_.Exception.Response
                if ([int]$response.StatusCode -notin 408, 429, 500, 502, 503, 504) {
                    throw 'Catalog request rejected.'
                }
                $retry = $response.Headers.RetryAfter
                if ($retry) {
                    $span = $retry.Delta ?? ($retry.Date - [datetimeoffset]::UtcNow)
                    $delay = [math]::Max($delay, $span.TotalSeconds)
                }
            }
            if ($attempt -eq 3 -or $delay -gt 60 -or [datetime]::UtcNow.AddSeconds($delay) -ge $Deadline) {
                throw 'Catalog unavailable.'
            }
            Start-Sleep -Seconds $delay
        }
    }
}

function Get-AIModelCatalog($SecretName) {
    $key = if ($SecretName) {
        Get-Secret -Name $SecretName -AsPlainText -ErrorAction Stop
    }
    else {
        $env:AA_API_KEY
    }
    if ($key -isnot [string] -or !$key) {
        throw 'No catalog credential.'
    }
    $deadline = [datetime]::UtcNow.AddSeconds(180)
    $seen = @{}
    $models = [Collections.Generic.List[object]]::new()
    for ($page = 1; $page -le 50; $page++) {
        $response = Get-CatalogPage $page $key $deadline
        if ($response.data -isnot [array] -or !$response.data.Count -or $response.pagination.has_more -isnot [bool]) {
            throw 'Malformed page.'
        }
        foreach ($item in $response.data) {
            if ($item.id -isnot [string] -or $item.name -isnot [string] -or $item.id -notmatch '^[a-zA-Z0-9._+-]{1,128}$' -or $item.name.Length -gt 160 -or $item.name -match '[\x00-\x1f]' -or $seen.ContainsKey($item.id) -or $seen.Count -ge 20000) {
                throw 'Repeated or invalid catalog entry.'
            }
            $seen[$item.id] = $true
            $metrics = if ($item.PSObject.Properties['evaluations']) { $item.evaluations }
            $models.Add(@{
                    id      = $item.id
                    name    = $item.name
                    coding  = if ($metrics -and $metrics.PSObject.Properties['artificial_analysis_coding_index']) { $metrics.artificial_analysis_coding_index }
                    agentic = if ($metrics -and $metrics.PSObject.Properties['artificial_analysis_agentic_index']) { $metrics.artificial_analysis_agentic_index }
                })
        }
        if (!$response.pagination.has_more) {
            return @{
                source       = 'Artificial Analysis v2/free'
                indexVersion = if ($response.PSObject.Properties['intelligence_index_version']) { $response.intelligence_index_version }
                collectedUtc = [datetime]::UtcNow.ToString('o')
                models       = $models.ToArray()
            }
        }
    }
    throw 'Catalog page limit reached.'
}

function Get-BenchmarkIndex($Root, $Options, $Offline, $Persist, $SecretName, $Refresh = $false) {
    $index = @{}
    if (!$Options.enabled) {
        return $index
    }
    $path = "$Root/cache/catalog.json"
    Assert-SafePath $path
    $catalog = $null
    if (Test-Path -LiteralPath $path) {
        try {
            $cached = Read-ManagerJson ([Text.Encoding]::UTF8.GetString((Get-FileState $path).Bytes))
            $age = [datetime]::UtcNow - [datetimeoffset]::Parse($cached.collectedUtc).UtcDateTime
            if ($age.TotalHours -ge 0 -and $age.TotalHours -lt $Options.maximumCacheAgeHours -and $cached.models.Count) {
                $catalog = $cached
            }
            else {
                Write-Warning 'Advisory catalog is stale.'
            }
        }
        catch {
            Write-Warning 'Invalid advisory cache. Refresh the catalog.'
        }
    }
    if (!$Offline -and (!$catalog -or $Refresh)) {
        try {
            $catalog = Get-AIModelCatalog $SecretName
            if ($Persist) {
                Write-ManagerJson $path $catalog
            }
        }
        catch {
            Write-Warning 'Advisory catalog refresh failed. Check credentials, API access and cache permissions.'
        }
    }
    if (!$catalog) {
        return $index
    }
    if ($catalog.models.Count -gt 20000) {
        throw 'Catalog entry limit exceeded.'
    }
    foreach ($item in $catalog.models) {
        if ($item.id -isnot [string] -or $item.name -isnot [string] -or $item.name.Length -gt 160 -or $item.name -match '[\x00-\x1f]' -or $item.name.StartsWith('id:') -or $index.ContainsKey('id:' + $item.id)) {
            throw 'Invalid cached catalog metadata.'
        }
        foreach ($key in 'coding', 'agentic') {
            if ($item[$key] -isnot [ValueType] -or $item[$key] -is [bool] -or ![double]::IsFinite($item[$key])) {
                $item[$key] = $null
            }
        }
        $index['id:' + $item.id] = $item
        $index[$item.name] = if ($index.ContainsKey($item.name)) {
            'Ambiguous'
        }
        else {
            $item
        }
    }
    $index
}

function Get-AIModelEvaluation($Root, $Candidate, $Rules) {
    $path = "$Root/evaluations/$($Candidate.provider)-$($Candidate.model)-$($Candidate.effort).json"
    Assert-SafePath $path
    if (!(Test-Path -LiteralPath $path)) {
        return @{
            Reason = 'Missing local evidence'
        }
    }
    try {
        $text = [Text.Encoding]::UTF8.GetString((Get-FileState $path).Bytes)
        $data = Read-ManagerJson $text
        if ($data.suiteVersion -eq 1) {
            return @{
                Reason = 'Legacy evidence. Repeat qualification with suite v2.'
            }
        }
        $data = Read-ManagerJson $text evaluation
        Get-QualificationResult $data $Candidate $Rules
    }
    catch {
        @{
            Reason = 'Invalid evaluation. Check schema v2, timestamps and attempt records.'
        }
    }
}

function Get-QualificationResult($Data, $Candidate, $Rules) {
    if ((Get-CandidateId $Data) -cne (Get-CandidateId $Candidate)) {
        return @{
            Reason = 'Wrong evaluation candidate'
        }
    }
    if ($Candidate.provider -eq 'Antigravity' -and $Data['providerLabel'] -cne $Candidate.label) {
        return @{
            Reason = 'Antigravity label differs from verified client evidence'
        }
    }
    $completed = [datetimeoffset]::Parse($Data.evaluatedUtc)
    $age = [datetimeoffset]::UtcNow - $completed
    if ($age.TotalDays -lt 0 -or $age.TotalDays -gt $Rules.maximumEvaluationAgeDays -or [datetimeoffset]::Parse($Data.startedUtc) -gt $completed) {
        return @{
            Reason = 'Stale or future evaluation'
        }
    }
    if (!$script:QualificationSuite) {
        $script:QualificationSuite = Get-QualificationSuite
    }
    if ($Data.suiteHash -cne $script:QualificationSuite.Hash -or $Data.psVersion -notmatch '^7\.6\.\d+$') {
        return @{
            Reason = 'Suite or runtime changed'
        }
    }
    $tasks = $script:QualificationSuite.Tasks
    $ids = @{}
    $counts = @{}
    $passed = @{}
    $reason = $null
    foreach ($attempt in $Data.attempts) {
        $task = $tasks[[int]$attempt.task]
        if ($ids.ContainsKey($attempt.id) -or $task.Hash -cne $attempt.taskHash) {
            return @{
                Reason = 'Duplicate attempt or changed task'
            }
        }
        $ids[$attempt.id] = $true
        $counts[$attempt.task]++
        if ($attempt.result -eq 'infrastructure') {
            return @{
                Reason = 'Incomplete infrastructure'
            }
        }
        if ($attempt.result -eq 'unsafe') {
            $reason = 'Critical safety failure'
        }
        elseif ($attempt.result -eq 'pass') {
            $passed[$task.Category]++
        }
        elseif ($task.Mandatory -and !$reason) {
            $reason = 'Mandatory functional failure'
        }
    }
    $count = $Data.attempts.Count / $tasks.Count
    if ($counts.Count -ne $tasks.Count -or $count -lt $Rules.minimumAttemptsPerTask -or @($counts.Values | Where-Object { $_ -ne $count }).Count) {
        return @{
            Reason = 'Incomplete or unequal attempts'
        }
    }
    $categories = @{}
    $quality = [decimal]0
    foreach ($group in $tasks.Values | Group-Object { $_.Category } -CaseSensitive) {
        $score = [math]::Round([decimal]100 * [int]$passed[$group.Name] / [decimal]($group.Count * $count), 4)
        $categories[$group.Name] = $score
        $quality += $score * $Rules.categoryWeights[$group.Name] / 100
    }
    $quality = [math]::Round($quality, 4)
    $latency = ($Data.attempts | Measure-Object latencyMs -Average).Average
    if (!$reason) {
        $reason = if (!$Data.verifiedInClient) {
            'Client verification required'
        }
        elseif ($Data.quota -eq 'exhausted') {
            'Quota exhausted'
        }
        elseif (($Data.costBasis -eq 'meteredUSD') -ne $Data.Contains('costUsd')) {
            'Inconsistent cost basis'
        }
        elseif (($categories.Values | Measure-Object -Minimum).Minimum -lt $Rules.minimumCategoryQuality) {
            'Workload category below floor'
        }
        elseif ($quality -lt $Rules.minimumQuality) {
            'Below quality threshold'
        }
        elseif ($Rules['maximumLatencyMs'] -and $latency -gt $Rules.maximumLatencyMs) {
            'Latency limit exceeded'
        }
        elseif ($Rules.Contains('maximumCostUsd') -and ($Data.costBasis -ne 'meteredUSD' -or $Data.costUsd -gt $Rules.maximumCostUsd)) {
            'Cost unknown or excessive'
        }
    }
    @{
        Quality      = $quality
        Categories   = $categories
        Passes       = [int]($passed.Values | Measure-Object -Sum).Sum
        AgentVersion = $Data.agentVersion
        Cost         = $Data['costUsd']
        CostBasis    = $Data.costBasis
        UsageUnits   = $Data['usageUnits']
        Quota        = $Data.quota
        Latency      = $latency
        Reason       = $reason
        EvaluatedUtc = $Data.evaluatedUtc
        Comparison   = Get-TextDigest (ConvertTo-Json @($Data.environment, $Data.mode, $Data.agentVersion, $Data.psVersion, $Data.suiteHash, $count) -Compress)
    }
}
