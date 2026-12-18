Import-Module "$PSScriptRoot/../../src/AIModelManager"

Describe 'Advisory catalog' {
    InModuleScope AIModelManager {
        It 'retries transient errors and redacts request exceptions' {
            Mock Start-Sleep {}
            Mock Request-CatalogPage {
                throw [Net.Http.HttpRequestException]::new('sensitive-key')
            }
            $diagnostics = & {
                try {
                    Get-CatalogPage 1 'sensitive-key' ([datetime]::UtcNow.AddMinutes(2))
                }
                catch {
                    $_.Exception.Message
                }
            } *>&1 | Out-String
            $diagnostics | Should -Match 'Catalog unavailable'
            $diagnostics | Should -Not -Match 'sensitive-key'
            Should -Invoke Request-CatalogPage -Times 3 -Exactly
            Should -Invoke Start-Sleep -Times 2 -Exactly
        }
        It 'does not retry unrelated input and protocol failures' {
            Mock Request-CatalogPage {
                throw 'sensitive-key'
            }
            { Get-CatalogPage 1 'sensitive-key' ([datetime]::UtcNow.AddMinutes(2)) } | Should -Throw 'Permanent catalog request failure.'
            Should -Invoke Request-CatalogPage -Times 1 -Exactly
        }
        It 'honors rate limits and stops immediately on authentication failure' {
            Mock Start-Sleep {}
            Mock Request-CatalogPage {
                $response = [Net.Http.HttpResponseMessage]::new(429)
                $response.Headers.RetryAfter = [Net.Http.Headers.RetryConditionHeaderValue]::new([timespan]::FromSeconds(12))
                throw [Microsoft.PowerShell.Commands.HttpResponseException]::new('sensitive', $response)
            }
            { Get-CatalogPage 1 'fixture' ([datetime]::UtcNow.AddMinutes(2)) } | Should -Throw '*unavailable*'
            Should -Invoke Start-Sleep -Times 2 -Exactly -ParameterFilter { $Seconds -eq 12 }
            Mock Request-CatalogPage {
                throw [Microsoft.PowerShell.Commands.HttpResponseException]::new('sensitive', [Net.Http.HttpResponseMessage]::new(401))
            }
            { Get-CatalogPage 1 'fixture' ([datetime]::UtcNow.AddMinutes(2)) } | Should -Throw '*rejected*'
            Should -Invoke Request-CatalogPage -Times 4 -Exactly
        }

        It 'stops on repeated IDs and malformed pagination' {
            $previous = $env:AA_API_KEY
            try {
                $env:AA_API_KEY = 'test'
                Mock Get-CatalogPage {
                    @{
                        data       = @(
                            @{
                                id          = 'a'
                                name        = 'model'
                                evaluations = @{
                                    artificial_analysis_coding_index  = 1
                                    artificial_analysis_agentic_index = $null
                                }
                            })
                        pagination = @{
                            has_more = $true
                        }
                    }
                }
                { Get-AIModelCatalog } | Should -Throw '*Repeated*'
                Mock Get-CatalogPage {
                    @{
                        data       = @(1)
                        pagination = @{
                            has_more = 'yes'
                        }
                    }
                }
                { Get-AIModelCatalog } | Should -Throw '*Malformed*'
            }
            finally {
                $env:AA_API_KEY = $previous
            }
        }
        It 'reports ambiguous names and missing advisory data without permitting a switch' {
            $candidate = @{
                provider      = 'Codex'
                model         = 'demo'
                effort        = 'low'
                approved      = $true
                benchmarkName = 'demo'
            }
            $evidence = @{Reason = 'Missing local evidence' }
            $row = Get-CandidateScore $candidate $evidence @{
                demo = @{
                    coding  = 50
                    agentic = $null
                }
            } $true
            $row.Advisory | Should -Match 'agentic'
            $row.Eligible | Should -BeFalse
            (Get-CandidateScore $candidate $evidence @{demo = 'Ambiguous' } $true).Advisory | Should -Match 'Ambiguous'
        }
        It 'uses a fresh cache without issuing requests and allows explicit refresh' {
            $options = @{enabled = $true; maximumCacheAgeHours = 24 }
            $catalog = @{collectedUtc = [datetime]::UtcNow.ToString('o'); models = @(@{id = 'a'; name = 'demo'; coding = 44; agentic = 33 }) }
            Write-ManagerJson "$TestDrive/cache/catalog.json" $catalog
            Mock Get-AIModelCatalog {
                throw 'unavailable'
            }
            (Get-BenchmarkIndex $TestDrive $options $false $false)['demo'].coding | Should -Be 44
            Should -Invoke Get-AIModelCatalog -Exactly -Times 0
            $null = Get-BenchmarkIndex $TestDrive $options $false $false '' $true
            Should -Invoke Get-AIModelCatalog -Exactly -Times 1
        }
    }
}

Describe 'Scheduled task registration' {
    It 'rejects an unrelated task before registration' {
        Mock Get-ScheduledTask {
            [pscustomobject]@{
                TaskName  = 'AIModelManager'
                Principal = @{
                    UserId = 'different'
                }
            }
        }
        Mock Register-ScheduledTask {
            throw 'unexpected registration'
        }
        { & "$PSScriptRoot/../../Register-AIModelTask.ps1" -WhatIf -PolicyPath "$PSScriptRoot/../../policy.json" } | Should -Throw '*Existing task*'
        Should -Invoke Register-ScheduledTask -Times 0
    }
}
