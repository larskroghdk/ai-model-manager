function Get-ProviderCapability($Name, $Candidates, $Offline) {
    $capability = [ordered]@{
        Provider   = $Name
        CheckedUtc = [datetime]::UtcNow.ToString('o')
        Status     = 'Unavailable'
        Version    = $null
        Pairs      = @()
        Guidance   = 'Check sign-in and client version.'
    }
    if ($Name -eq 'Claude') {
        $capability.Status = 'AdvisoryOnly'
        $capability.Guidance = (Get-ClaudeAvailability).Guidance
    }
    elseif ($Name -eq 'Copilot') {
        $capability.Status = 'AdvisoryOnly'
        $capability.Guidance = Get-CopilotGuidance
    }
    elseif ($Offline) {
        $capability.Guidance = 'Offline. Account access was not checked.'
    }
    else {
        try {
            $capability.Version = Get-ClientVersion $Name
            $pairs = if ($Name -eq 'Codex') {
                Get-CodexAvailability
            }
            else {
                Get-AntigravityAvailability $Candidates
            }
            $capability.Pairs = @($pairs | Where-Object { $_ -cmatch '^(Codex|Antigravity)/[A-Za-z0-9._-]{1,128}/(low|medium|high|xhigh|max)$' } | Sort-Object -Unique -CaseSensitive)
            if ($capability.Pairs.Count) {
                $capability.Status = 'Discovered'
                $capability.Guidance = 'Client listing only. Verify in a new session.'
            }
        }
        catch {
            $capability.Guidance = 'Discovery failed. Check sign-in, client version and model list.'
        }
    }
    [pscustomobject]$capability
}

function Get-ModelPlan($Root, $Policy, $Paths, $Names, $Index, $Offline, $Preview, $Initialize, $Discover) {
    $history = Get-SwitchHistory $Root
    $report = [ordered]@{
        CollectedUtc    = [datetime]::UtcNow.ToString('o')
        EditorOverrides = @(Get-EditorOverride)
        Capabilities    = @()
        Rankings        = @()
        Decisions       = @()
        Shortlist       = @()
        BackupId        = $null
        Status          = 'Reported'
        ExitCode        = 0
    }
    $changes = @()
    $blocked = $false
    $script:QualificationSuite = $null
    foreach ($name in 'Claude', 'Codex', 'Antigravity', 'Copilot') {
        if ($Names -and $name -notin $Names) {
            continue
        }
        $candidates = @($Policy.candidates | Where-Object provider -CEQ $name)
        $state = @{Conflicts = @(); Model = $null; Effort = $null }
        if ($name -ne 'Copilot' -and $Paths.Contains($name)) {
            try {
                $state = Get-ProviderState $name $Paths[$name] $candidates
            }
            catch {
                $state.Conflicts = @('Cannot safely read settings. Verify configuration and parser installation.')
            }
        }
        $capability = Get-ProviderCapability $name $candidates ($Offline -or $Preview -or $state.Conflicts.Count -or (!$candidates.Count -and !$Discover))
        $report.Capabilities += $capability
        $rows = @(foreach ($candidate in $candidates) {
                try {
                    $evaluation = Get-AIModelEvaluation $Root $candidate $Policy.selection
                }
                catch {
                    $evaluation = @{
                        Reason = 'Evidence path is unavailable or redirected.'
                    }
                }
                if ($capability.Version -and $evaluation['AgentVersion'] -and $capability.Version -cne $evaluation.AgentVersion) {
                    $evaluation.Reason = 'Client version changed. Repeat qualification.'
                }
                Get-CandidateScore $candidate $evaluation $Index ((Get-CandidateId $candidate) -cin $capability.Pairs)
            })
        $report.Rankings += @($rows | Sort-Object Comparison, @{Expression = 'Quality'; Descending = $true }, Model, Effort)
        $decisionRows = $rows
        if ($Preview) {
            $decisionRows = @(foreach ($row in $rows) {
                    $copy = $row.PSObject.Copy()
                    $copy.Eligible = $row.MeetsPolicy
                    $copy
                })
        }
        $decision = Select-AIModel $decisionRows $state $Policy.selection $history[$name] $Initialize
        if ($capability.Status -eq 'AdvisoryOnly') {
            $decision = @{Code = 'AdvisoryOnly'; Reason = $capability.Guidance }
        }
        $winner = $decision['Winner']
        if ($Preview -and $winner) {
            $decision.Reason = 'Preview only. Availability unverified.'
        }
        if ($winner) {
            $candidate = $candidates | Where-Object { $_.model -ceq $winner.Model -and $_.effort -ceq $winner.Effort }
            try {
                Assert-ProviderDestination $name $state.Path
                $changes += @(Get-AIModelChange $state $candidate)
            }
            catch {
                $decision = @{
                    Code   = 'Conflict'
                    Reason = 'Cannot safely prepare user settings. Verify location, format and permissions.'
                }
            }
        }
        if ($decision.Code -notin 'Recommended', 'Retained', 'AdvisoryOnly' -and @($rows | Where-Object Approved).Count) { $blocked = $true }
        $report.Decisions += [pscustomobject]@{
            Provider      = $name
            CurrentModel  = $state.Model
            CurrentEffort = $state.Effort
            Code          = $decision.Code
            Decision      = $decision.Reason
            Proposed      = if ($winner) { Get-CandidateId $winner }
            Conflicts     = $state.Conflicts -join ', '
        }
        if ($Discover) {
            $report.Shortlist += @($rows | Where-Object { $_.Available -and $null -ne $_.Coding -and $null -ne $_.Agentic } | Sort-Object Coding, Agentic -Descending | Select-Object -First 3 -Property Provider, Model, Effort, Coding, Agentic)
        }
    }
    if ($Discover) {
        $report.PublicCandidates = @($Index.Keys | Where-Object { $_.StartsWith('id:') } | ForEach-Object { $Index[$_] } | Where-Object { $null -ne $_.coding -and $null -ne $_.agentic } | Sort-Object coding, agentic -Descending | Select-Object -First 10 -Property id, name, coding, agentic)
    }
    @{
        Report  = $report
        Changes = $changes
        Blocked = $blocked
    }
}
