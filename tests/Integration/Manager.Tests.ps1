Import-Module "$PSScriptRoot/../../src/AIModelManager"

Describe 'Manager orchestration' {
    InModuleScope AIModelManager {
        It 'exports a complete evidence pack and refuses to overwrite it silently' {
            $previous = $env:LOCALAPPDATA
            try {
                $env:LOCALAPPDATA = $TestDrive
                . "$script:Repository/tests/Fixtures/Evaluation.ps1"
                $policy = Get-AIModelPolicy "$script:Repository/policy.json" '.' $false
                $data = Get-TestEvaluation $policy.candidates[1]
                $session = "$TestDrive/session"
                foreach ($attempt in $data.attempts) {
                    Write-ManagerJson "$session/attempt-$($attempt.id).json" $attempt
                }
                $data.Remove('attempts')
                Write-ManagerJson "$session/session.json" $data
                $export = "$script:Repository/benchmarks/Export-Evaluation.ps1"
                (& $export -ResultsPath $session).Quality | Should -Be 100
                { & $export -ResultsPath $session } | Should -Throw '*Existing evidence*'
                (Get-AIModelEvaluation "$TestDrive/AIModelManager" $policy.candidates[1] $policy.selection).Quality | Should -Be 100
            }
            finally {
                $env:LOCALAPPDATA = $previous
            }
        }
        It 'initializes a verified Codex pair, keeps it on repeat and restores offline' {
            $previous = $env:LOCALAPPDATA
            try {
                $env:LOCALAPPDATA = $TestDrive
                $root = "$TestDrive/AIModelManager"
                $policy = Get-AIModelPolicy "$script:Repository/policy.json" $root $false
                $candidate = $policy.candidates[1]
                $candidate.approved = $true
                $policy.benchmarks.artificialAnalysis.enabled = $false
                Write-ManagerJson "$root/policy.json" $policy
                Mock Get-ProviderPath {
                    @{
                        Codex = "$env:LOCALAPPDATA/config.toml"
                    }
                }
                Mock Get-CodexAvailability { 'Codex/gpt-6.3-astra/high' }
                Mock Get-EditorOverride {}
                Mock Get-ClientVersion { '0.1.1' }
                . "$script:Repository/tests/Fixtures/Evaluation.ps1"
                $data = Get-TestEvaluation $candidate
                Write-ManagerJson "$root/evaluations/Codex-$($candidate.model)-high.json" $data
                { Invoke-AIModelManager -Apply -Provider Codex } | Should -Throw '*blocked*'
                $preview = Invoke-AIModelManager -Apply -Provider Codex -Initialize -WhatIf
                $preview.Decisions[0].Decision | Should -Match 'unverified'
                Test-Path "$TestDrive/config.toml" | Should -BeFalse
                $first = Invoke-AIModelManager -Apply -Provider Codex -Initialize
                $first.BackupId | Should -Not -BeNullOrEmpty
                $policy.candidates[0].approved = $true
                Write-ManagerJson "$root/policy.json" $policy
                $again = Invoke-AIModelManager -Apply -Provider Claude, Codex
                $again.BackupId | Should -BeNullOrEmpty
                ($again.Decisions | Where-Object Provider -EQ 'Claude').Code | Should -Be 'AdvisoryOnly'
                ($again.Decisions | Where-Object Provider -EQ 'Codex').CurrentModel | Should -BeExactly $candidate.model
                (Invoke-AIModelManager -ListBackups).Integrity | Should -Be 'Verified'
                (Get-SwitchHistory $root).Contains('Codex') | Should -BeTrue
                $restored = Invoke-AIModelManager -Restore $first.BackupId
                $restored.Note | Should -Match 'approved'
                (Get-SwitchHistory $root).Contains('Codex') | Should -BeTrue
                Test-Path "$TestDrive/config.toml" | Should -BeFalse
                $retained = Invoke-AIModelManager -Apply -Initialize -Provider Codex
                $retained.Decisions[0].Decision | Should -Match 'cooldown'
                $retained.BackupId | Should -BeNullOrEmpty
                Test-Path "$TestDrive/config.toml" | Should -BeFalse
                $policy.selection.minimumSwitchIntervalDays = 0
                Write-ManagerJson "$root/policy.json" $policy
                $script:originalWriter = (Get-Command Write-ManagerJson).ScriptBlock
                Mock Write-ManagerJson { & $script:originalWriter $Path $Data }
                Mock Write-ManagerJson -ParameterFilter { $Path -like '*reports*' } { throw 'Injected publication failure' }
                { Invoke-AIModelManager -Apply -Initialize -Provider Claude, Codex } | Should -Throw '*one provider*'
                $committed = Invoke-AIModelManager -Apply -Initialize -Provider Codex -WarningAction SilentlyContinue
                $committed.Status | Should -Be 'Committed'
                $committed.ExitCode | Should -Be 6
                $committed.BackupId | Should -Not -BeNullOrEmpty
                Get-Content "$TestDrive/config.toml" -Raw | Should -Match $candidate.model
                $null = Invoke-AIModelManager -Restore $committed.BackupId
                Test-Path "$TestDrive/config.toml" | Should -BeFalse
            }
            finally {
                $env:LOCALAPPDATA = $previous
            }
        }
        It 'applies a scheduled quality switch only for a closed client with a qualified version' {
            $previous = $env:LOCALAPPDATA
            try {
                $env:LOCALAPPDATA = $TestDrive
                $root = "$TestDrive/AIModelManager"
                $policy = Get-AIModelPolicy "$script:Repository/policy.json" $root $false
                $incumbent = $policy.candidates[1]
                $incumbent.approved = $true
                $challenger = $incumbent.Clone()
                $challenger.effort = 'xhigh'
                $policy.candidates += $challenger
                $policy.benchmarks.artificialAnalysis.enabled = $false
                $policy.selection.minimumSwitchIntervalDays = 0
                $policy.scheduledClients = @{Codex = '0.1.2' }
                Write-ManagerJson "$root/policy.json" $policy
                $config = "$TestDrive/config.toml"
                Set-Content -LiteralPath $config -Value "model = `"$($incumbent.model)`"`nmodel_reasoning_effort = `"high`"" -NoNewline
                $original = (Get-FileState $config).Hash
                Mock Get-ProviderPath { @{Codex = "$env:LOCALAPPDATA/config.toml" } }
                Mock Get-CodexAvailability { "Codex/$($incumbent.model)/high", "Codex/$($incumbent.model)/xhigh" }
                Mock Get-EditorOverride {}
                Mock Get-ClientVersion { '0.1.1' }
                Mock Get-Process {}
                . "$script:Repository/tests/Fixtures/Evaluation.ps1"
                $weaker = Get-TestEvaluation $incumbent
                foreach ($entry in $weaker.attempts[0..3]) { $entry.result = 'fail' }
                Write-ManagerJson "$root/evaluations/Codex-$($incumbent.model)-high.json" $weaker
                Write-ManagerJson "$root/evaluations/Codex-$($incumbent.model)-xhigh.json" (Get-TestEvaluation $challenger)
                { Invoke-AIModelManager -Apply -Provider Codex -Scheduled } | Should -Throw '*installed version*'
                $policy.scheduledClients = @{Codex = '0.1.1' }
                Write-ManagerJson "$root/policy.json" $policy
                Mock Get-Process { [pscustomobject]@{Name = 'codex' } }
                { Invoke-AIModelManager -Apply -Provider Codex -Scheduled } | Should -Throw '*active client*'
                (Get-FileState $config).Hash | Should -BeExactly $original
                Mock Get-Process {}
                $result = Invoke-AIModelManager -Apply -Provider Codex -Scheduled
                $result.Status | Should -Be 'Committed'
                $result.Decisions[0].Decision | Should -Be 'Quality improvement'
                Get-Content -LiteralPath $config -Raw | Should -Match 'model_reasoning_effort = "xhigh"'
            }
            finally {
                $env:LOCALAPPDATA = $previous
            }
        }
    }
}
