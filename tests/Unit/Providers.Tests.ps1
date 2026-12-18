Import-Module "$PSScriptRoot/../../src/AIModelManager"

Describe 'Provider discovery' {
    InModuleScope AIModelManager {
        It 'ignores workspace redirection when resolving write targets' {
            $previous = $env:CODEX_HOME
            try {
                $env:CODEX_HOME = Join-Path $TestDrive '.codex'
                (Get-ProviderPath).Codex | Should -Not -Be "$env:CODEX_HOME/config.toml"
                { Assert-ProviderDestination Codex "$env:CODEX_HOME/config.toml" } | Should -Throw
                { Assert-ProviderDestination Codex '\\server\share\config.toml' } | Should -Throw
            }
            finally {
                $env:CODEX_HOME = $previous
            }
        }
        It 'requires a signed-in account before accepting model and effort pairs' {
            Mock Start-ProviderProcess {
                @{
                    StandardInput = [IO.StringWriter]::new()
                }
            }
            Mock Stop-ProviderProcess {}
            Mock Invoke-CodexRequest {
                switch ($Method) {
                    'initialize' { @{} }
                    'account/read' { @{account = @{type = 'chatgpt' } } }
                    'model/list' {
                        @{data = @(@{model = 'fixture'; supportedReasoningEfforts = @(@{reasoningEffort = 'high' }) }); nextCursor = $null }
                    }
                }
            }
            Get-CodexAvailability | Should -BeExactly 'Codex/fixture/high'
            Mock Invoke-CodexRequest { @{account = $null } } -ParameterFilter { $Method -eq 'account/read' }
            { Get-CodexAvailability } | Should -Throw '*signed-in*'
            Should -Invoke Stop-ProviderProcess -Exactly -Times 2
        }
        It 'blocks a new-thread override while retaining user defaults' {
            $path = "$TestDrive/config.toml"
            @('model = "old"', '[models.new_thread]', 'model = "override"') | Set-Content -LiteralPath $path
            $state = Get-ProviderState Codex $path @()
            $state.Model | Should -BeExactly 'old'
            $state.Conflicts | Should -Contain 'Profile or new-thread override'
            { Get-AIModelChange $state @{model = 'other'; effort = 'low' } } | Should -Throw '*overrides*'
        }
        It 'maps Antigravity labels only when unique and recognizes a no-op' {
            $candidate = @{
                provider = 'Antigravity'
                model    = 'fixture-high'
                label    = 'Fixture (High)'
                effort   = 'high'
            }
            $path = "$TestDrive/agy.json"
            Write-ManagerJson $path @{model = $candidate.label }
            $state = Get-ProviderState Antigravity $path @($candidate)
            $state.Effort | Should -BeExactly 'high'
            Get-AIModelChange $state $candidate | Should -BeNullOrEmpty
            (Get-ProviderState Antigravity $path @($candidate, $candidate)).Effort | Should -BeNullOrEmpty
        }
        It 'ignores commented editor settings and hides configured values' {
            $previous = $env:APPDATA
            Push-Location $TestDrive
            try {
                $env:APPDATA = $TestDrive
                $null = New-Item -ItemType Directory -Force "$TestDrive/Code/User"
                @('{', '// "chat.defaultModel": "ignored",', '"inlineChat.defaultModel": "synthetic-secret",', '}') | Set-Content "$TestDrive/Code/User/settings.json"
                $overrides = @(Get-EditorOverride)
                $overrides.Count | Should -Be 1
                $overrides[0] | Should -Match 'inlineChat.defaultModel in user'
                $overrides[0] | Should -Not -Match 'synthetic-secret'
            }
            finally {
                Pop-Location
                $env:APPDATA = $previous
            }
        }
        It 'does not treat a Claude login or Copilot picker as an entitlement' {
            (Get-ClaudeAvailability).Status | Should -Be 'AdvisoryOnly'
            Get-CopilotGuidance | Should -Match 'picker'
            {
                Get-AIModelChange @{
                    Name      = 'Claude'
                    Model     = 'old'
                    Effort    = 'low'
                    Conflicts = @()
                } @{
                    model  = 'fixture'
                    effort = 'max'
                }
            } | Should -Throw '*advisory*'
        }
    }
}
