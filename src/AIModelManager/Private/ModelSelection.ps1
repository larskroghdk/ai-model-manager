function Get-CandidateScore($Candidate, $Evaluation, $Index, $Available) {
    $source = if ($Candidate['benchmarkId']) {
        $Index['id:' + $Candidate.benchmarkId]
    }
    elseif ($Candidate['benchmarkName']) {
        $Index[$Candidate.benchmarkName]
    }
    $status = if (!$source) {
        'Missing benchmark'
    }
    elseif ($source -is [string]) {
        'Ambiguous benchmark'
    }
    else {
        $missing = @('coding', 'agentic' | Where-Object { $source[$_] -isnot [ValueType] -or $source[$_] -is [bool] -or ![double]::IsFinite($source[$_]) })
        if ($missing.Count) {
            "Invalid or missing: $($missing -join ', ')"
        }
        else {
            'Advisory only'
        }
    }
    $reasons = @(
        if (!$Candidate.approved) {
            'Unapproved'
        }
        if (!$Available) {
            'Availability unverified'
        }
        if ($Evaluation.Reason) {
            $Evaluation.Reason
        }
    )
    [pscustomobject]@{
        Provider        = $Candidate.provider
        Model           = $Candidate.model
        Effort          = $Candidate.effort
        Approved        = $Candidate.approved
        Available       = $Available
        Quality         = $Evaluation['Quality']
        CategoryQuality = $Evaluation['Categories']
        AgentVersion    = $Evaluation['AgentVersion']
        CostBasis       = $Evaluation['CostBasis']
        Quota           = $Evaluation['Quota']
        UsageUnits      = $Evaluation['UsageUnits']
        Passes          = $Evaluation['Passes']
        CostUsd         = $Evaluation['Cost']
        LatencyMs       = $Evaluation['Latency']
        EvaluatedUtc    = $Evaluation['EvaluatedUtc']
        Comparison      = $Evaluation['Comparison']
        Advisory        = $status
        Coding          = if ($source -is [Collections.IDictionary] -and $source.coding -is [ValueType]) { $source.coding }
        Agentic         = if ($source -is [Collections.IDictionary] -and $source.agentic -is [ValueType]) { $source.agentic }
        MeetsPolicy     = $Candidate.approved -and !$Evaluation.Reason
        Eligible        = !$reasons.Count
        Reasons         = $reasons -join ', '
    }
}

function Test-CategoryRegression($Current, $Challenger, $Limit) {
    if (!$Current.CategoryQuality -or !$Challenger.CategoryQuality) {
        return $true
    }
    foreach ($name in $Current.CategoryQuality.Keys) {
        if ($null -eq $Challenger.CategoryQuality[$name] -or $Current.CategoryQuality[$name] - $Challenger.CategoryQuality[$name] -gt $Limit) {
            return $true
        }
    }
    $false
}

function Select-AIModel($Rows, $State, $Rules, $LastSwitch, $Initialize) {
    if ($State.Conflicts.Count) {
        return @{
            Code   = 'Conflict'
            Reason = 'Resolve possible overrides'
        }
    }
    $eligible = @($Rows | Where-Object Eligible)
    if (!$eligible.Count) {
        if (!@($Rows | Where-Object Approved).Count) {
            return @{
                Code   = 'Rejected'
                Reason = 'No approved candidate'
            }
        }
        if (!@($Rows | Where-Object { $_.Available -and $_.Approved }).Count) {
            return @{
                Code   = 'Unavailable'
                Reason = 'No verified approved pair'
            }
        }
        return @{
            Code   = 'InsufficientEvidence'
            Reason = 'Review local qualification results'
        }
    }
    $current = $Rows | Where-Object { $_.Model -ceq $State.Model -and $_.Effort -ceq $State.Effort } | Select-Object -First 1
    $baseline = $current -and $current.Eligible
    if (!$baseline -and !$Initialize) {
        return @{
            Code   = 'InsufficientEvidence'
            Reason = 'Review and initialize baseline manually'
        }
    }
    if ($baseline) {
        $eligible = @($eligible | Where-Object Comparison -CEQ $current.Comparison)
    }
    elseif (@($eligible.Comparison | Sort-Object -Unique -CaseSensitive).Count -ne 1) {
        return @{
            Code   = 'InsufficientEvidence'
            Reason = 'Incomparable evaluation environments'
        }
    }
    $reason = 'Initial qualification'
    $pool = $eligible
    if ($baseline) {
        $pool = @($eligible | Where-Object { $_.Quality -gt $current.Quality -and ($_.Quality - $current.Quality) -ge $Rules.minimumImprovement })
        $reason = 'Quality improvement'
        $cost = $Rules.costOptimization
        if (!$pool.Count -and $cost.enabled -and $current.CostBasis -ceq 'meteredUSD' -and $current.CostUsd -gt 0 -and $current.Passes -gt 0) {
            $pool = @($eligible | Where-Object { $_.CostBasis -ceq 'meteredUSD' -and $null -ne $_.CostUsd -and $_.Passes -gt 0 -and [decimal]$_.CostUsd * $current.Passes * 100 -le [decimal]$current.CostUsd * $_.Passes * (100 - $cost.minimumSavingsPercent) -and $current.Quality - $_.Quality -le $cost.maximumQualityDifference -and !(Test-CategoryRegression $current $_ $cost.maximumCategoryRegression) })
            $reason = 'Measured cost savings'
        }
        if (!$pool.Count) {
            return @{
                Code   = 'Retained'
                Reason = 'Retain current model'
            }
        }
    }
    if ($LastSwitch -and ([datetime]::UtcNow - [datetimeoffset]::Parse($LastSwitch).UtcDateTime).TotalDays -lt $Rules.minimumSwitchIntervalDays) {
        return @{
            Code   = 'Retained'
            Reason = 'Switch cooldown active'
        }
    }
    $order = @(@{Expression = 'Quality'; Descending = $true })
    if (!@($pool | Where-Object { $_.CostBasis -cne 'meteredUSD' -or $null -eq $_.CostUsd }).Count) {
        $order += 'CostUsd'
    }
    $order += 'LatencyMs', @{Expression = { [array]::IndexOf(@('low', 'medium', 'high', 'xhigh', 'max'), $_.Effort) } }, 'Model'
    $best = $pool | Sort-Object -Property $order | Select-Object -First 1
    @{
        Code   = 'Recommended'
        Reason = $reason
        Winner = $best
    }
}
