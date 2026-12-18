Import-Module "$PSScriptRoot/../../src/AIModelManager"

Describe 'Crash recovery in a disposable profile' {
    InModuleScope AIModelManager {
        It 'detects interrupted publication and restores the original file offline' {
            $previous = $env:LOCALAPPDATA
            try {
                $env:LOCALAPPDATA = $TestDrive
                $root = "$TestDrive/AIModelManager"
                Initialize-ManagerRoot $root
                $id = '20261218T100000Z-aabbccdd'
                $file = "$root/settings.json"
                Write-ManagerJson $file @{model = 'before' }
                $before = (Get-FileState $file).Hash
                & "$PSHOME/pwsh.exe" -NoProfile -File "$script:Repository/tests/Fixtures/Interrupt-Transaction.ps1" $root $id
                $LASTEXITCODE | Should -Be 77
                (Get-FileState $file).Hash | Should -Not -Be $before
                Mock Get-ProviderPath { @{Antigravity = "$env:LOCALAPPDATA/AIModelManager/settings.json" } }
                { Invoke-AIModelManager -Offline } | Should -Throw '*Recovery required*'
                (Invoke-AIModelManager -Restore $id).Status | Should -Be 'Restored'
                (Get-FileState $file).Hash | Should -BeExactly $before
                Get-PendingTransaction $root | Should -BeNullOrEmpty
            }
            finally {
                $env:LOCALAPPDATA = $previous
            }
        }
    }
}
