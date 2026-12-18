Import-Module "$PSScriptRoot/../../src/AIModelManager"

Describe 'Configuration changes in disposable directories' {
    InModuleScope AIModelManager {
        BeforeEach {
            $root = Join-Path $TestDrive ([guid]::NewGuid().ToString())
            Initialize-ManagerRoot $root
            Mock Get-ProviderPath { $paths }
            $script:backupId = '20261218T080000Z-a1b2c3d4'
            $paths = @{
                Antigravity = "$root/settings.json"
                Codex       = "$root/config.toml"
            }
            $candidate = @{
                model  = 'new'
                label  = 'new'
                effort = 'high'
            }
            $initial = Get-ProviderState Antigravity $paths.Antigravity @($candidate)
            $script:change = Get-AIModelChange $initial $candidate
        }
        It 'changes only the target token, preserving numeric precision and nested keys' {
            $inputText = '{"nested":{"model":"old"},"n":0.12345678901234567890123, "mo\u0064el" : "old"}'
            (ConvertTo-ModelJson $inputText 'new') | Should -BeExactly $inputText.Replace(': "old"', ': "new"')
            (ConvertTo-ModelJson '{"n":null}' 'new') | Should -BeExactly '{"n":null,"model":"new"}'
            { ConvertTo-ModelJson '{"model":1,"model":2}' 'x' } | Should -Throw
        }
        It 'edits only root TOML string values and preserves formatting and multiline content' {
            $text = Get-Content "$script:Repository/tests/Fixtures/config.toml" -Raw
            $new = ConvertTo-CodexConfiguration $text $candidate
            $new | Should -BeExactly $text.Replace('"old"', '"new"').Replace('"low"', '"high"')
            { ConvertTo-CodexConfiguration 'model = [' $candidate } | Should -Throw
        }
        It 'preserves JSON properties, restores original bytes and is idempotent' {
            $original = [Text.Encoding]::UTF8.GetBytes('{"unrelated":{"enabled":false},"model":"old"}')
            Write-ManagerFile $paths.Antigravity $original absent
            $state = Get-ProviderState Antigravity $paths.Antigravity @($candidate)
            $update = Get-AIModelChange $state $candidate
            Invoke-ConfigurationTransaction $root @($update) $script:backupId
            $updated = Get-ProviderState Antigravity $paths.Antigravity @($candidate)
            $updated.Settings.unrelated.enabled | Should -BeFalse
            Get-AIModelChange $updated $candidate | Should -BeNullOrEmpty
            $restore = @(Get-RestoreChange $root $script:backupId $paths)
            Invoke-ConfigurationTransaction $root $restore '20261218T080001Z-a1b2c3d5'
            (Get-FileState $paths.Antigravity).Hash | Should -BeExactly $state.File.Hash
        }
        It 'preserves external edits and rejects damaged backups' {
            Invoke-ConfigurationTransaction $root @($script:change) $script:backupId
            $restore = @(Get-RestoreChange $root $script:backupId $paths)
            $restore[0].After.Hash | Should -Be 'absent'
            Write-ManagerJson $paths.Antigravity @{model = 'edited' }
            { Get-RestoreChange $root $script:backupId $paths } | Should -Throw '*Later edits*'
            Write-ManagerJson "$root/backups/$script:backupId/Antigravity.bak" @{}
            { Get-RestoreChange $root $script:backupId $paths } | Should -Throw '*Invalid backup*'
        }
        It 'rejects a stale plan before any replacement' {
            $second = Get-AIModelChange (Get-ProviderState Codex $paths.Codex @()) $candidate
            Write-ManagerJson $paths.Codex @{}
            { Invoke-ConfigurationTransaction $root @($script:change, $second) $script:backupId } | Should -Throw '*No writes applied*'
            Test-Path -LiteralPath $paths.Antigravity | Should -BeFalse
            Test-Path -LiteralPath $paths.Codex | Should -BeTrue
        }
        It 'reverts provider files if switch history publication fails' {
            $script:stateAttempts = 0
            $script:writer = (Get-Command Write-ManagerJson).ScriptBlock
            Mock Write-ManagerJson { & $script:writer $Path $Data }
            Mock Write-ManagerJson -ParameterFilter { $Path -like '*/state.json' } {
                $script:stateAttempts++
                if ($script:stateAttempts -eq 1) {
                    throw 'Injected state failure'
                }
            }
            { Invoke-ConfigurationTransaction $root @($script:change) $script:backupId } | Should -Throw '*writes reverted*'
            Test-Path $paths.Antigravity | Should -BeFalse
            Get-PendingTransaction $root | Should -BeNullOrEmpty
        }
        It 'keeps a failed rollback verification pending and uses a real exception' {
            { Assert-RecoveredFile $paths.Antigravity 'wrong' } | Should -Throw 'Recovery failed.'
            $script:writer = (Get-Command Write-ManagerJson).ScriptBlock
            Mock Write-ManagerJson { & $script:writer $Path $Data }
            Mock Write-ManagerJson -ParameterFilter { $Path -like '*/state.json' } {
                throw 'Injected state failure'
            }
            Mock Assert-RecoveredFile {
                throw 'Recovery failed.'
            }
            { Invoke-ConfigurationTransaction $root @($script:change) $script:backupId } | Should -Throw '*Recovery required*Antigravity*'
            Get-PendingTransaction $root | Should -Be $script:backupId
        }
        It 'detects interrupted transactions' {
            Write-ManagerJson "$root/transactions/$script:backupId.json" @{status = 'pending' }
            Get-PendingTransaction $root | Should -Be $script:backupId
        }
        It 'refuses a manifest modified after commit' {
            Invoke-ConfigurationTransaction $root @($script:change) $script:backupId
            Write-ManagerJson "$root/backups/$script:backupId/manifest.json" @{}
            { Get-RestoreChange $root $script:backupId $paths } | Should -Throw '*integrity*'
        }
        It 'keeps recent reports and rejects a second writer' {
            Write-ManagerJson "$root/reports/$script:backupId.json" @{}
            $previous = $env:LOCALAPPDATA
            $env:LOCALAPPDATA = $root
            Initialize-ManagerRoot "$root/AIModelManager"
            $lock = [IO.File]::Open("$root/AIModelManager/manager.lock", 'OpenOrCreate', 'ReadWrite', 'None')
            try {
                $null = & "$PSHOME/pwsh.exe" -NoProfile -NonInteractive -File "$script:Repository/Update-AIModels.ps1" -Provider Copilot -Offline 2>&1
                $LASTEXITCODE | Should -Be 1
                Test-Path "$root/AIModelManager/reports" | Should -BeFalse
                $lock.Dispose()
                $null = & "$PSHOME/pwsh.exe" -NoProfile -NonInteractive -File "$script:Repository/Update-AIModels.ps1" -Provider Copilot -Offline
                $LASTEXITCODE | Should -Be 0
                Test-Path "$root/AIModelManager/reports" | Should -BeTrue
            }
            finally {
                $lock.Dispose()
                $env:LOCALAPPDATA = $previous
            }
            Invoke-StateRetention $root @{reportDays = 30; backupDays = 90 }
            Test-Path "$root/reports/$script:backupId.json" | Should -BeTrue
            [IO.File]::SetLastWriteTimeUtc("$root/reports/$script:backupId.json", [datetime]::UtcNow.AddDays(-31))
            Invoke-StateRetention $root @{reportDays = 30; backupDays = 90 }
            Test-Path "$root/reports/$script:backupId.json" | Should -BeFalse
        }
        It 'runs offline and WhatIf without writing agent settings' {
            $previous = $env:LOCALAPPDATA
            try {
                $env:LOCALAPPDATA = $root
                Mock Get-ProviderPath { @{Antigravity = "$env:LOCALAPPDATA/settings.json" } }
                Mock Get-EditorOverride {}
                $null = Invoke-AIModelManager -Apply -WhatIf
                Test-Path "$root/AIModelManager" | Should -BeFalse
                $null = Invoke-AIModelManager -Offline
                Test-Path "$root/AIModelManager/reports" | Should -BeTrue
                Test-Path $paths.Antigravity | Should -BeFalse
            }
            finally {
                $env:LOCALAPPDATA = $previous
            }
        }
    }
}
