Import-Module "$PSScriptRoot/../../src/AIModelManager"

Describe 'Policy and ranking' {
    InModuleScope AIModelManager {
        BeforeEach {
            $policy = Get-AIModelPolicy "$script:Repository/policy.json" $TestDrive $false
            $candidate = $policy.candidates[1]
            $candidate.approved = $true
            $script:state = @{Model = 'old'; Effort = 'high'; Conflicts = @() }
            $evaluation = @{Reason = $null; Quality = 90; Comparison = 'same'; Latency = 100; Passes = 144; Categories = @{Security = 100 } }
            $best = Get-CandidateScore $candidate $evaluation @{} $true
            $old = $best.PSObject.Copy()
            $old.Model = 'old'
            $old.Quality = 85
            $old.CategoryQuality = @{Security = 100 }
        }
        It 'rejects string approvals, duplicate keys and duplicate candidates' {
            $candidate.approved = 'true'
            { Read-ManagerJson (ConvertTo-Json $policy -Depth 10) policy } | Should -Throw
            { Read-ManagerJson '{"x":1,"x":2}' } | Should -Throw
            $candidate.approved = $true
            $policy.candidates += $candidate
            Write-ManagerJson "$TestDrive/bad.json" $policy
            { Get-AIModelPolicy "$TestDrive/bad.json" $TestDrive $true } | Should -Throw
        }
        It 'requires approval, availability and local results' {
            (Get-CandidateScore $candidate $evaluation @{} $false).Eligible | Should -BeFalse
            $candidate.approved = $false
            (Get-CandidateScore $candidate $evaluation @{} $true).Eligible | Should -BeFalse
            $candidate.approved = $true
            (Get-CandidateScore $candidate @{Reason = 'Missing local evidence' } @{} $true).Eligible | Should -BeFalse
        }
        It 'applies the threshold and cooldown independently of public scores' {
            $rows = @($old, $best)
            (Select-AIModel $rows $script:state $policy.selection $null $false).Winner.Model | Should -Be $best.Model
            (Select-AIModel $rows $script:state $policy.selection ([datetime]::UtcNow.ToString('o')) $false).Reason | Should -Match 'cooldown'
            $old.Quality = 86
            (Select-AIModel $rows $script:state $policy.selection $null $false).Reason | Should -Match 'Retain'
            $old.Quality = 90
            (Select-AIModel $rows $script:state $policy.selection $null $false).Reason | Should -Match 'Retain'
        }
        It 'blocks missing or incompatible baselines' {
            (Select-AIModel @($best) $script:state $policy.selection $null $false).Reason | Should -Match 'baseline'
            $old.Comparison = 'different'
            (Select-AIModel @($old, $best) $script:state $policy.selection $null $false).Reason | Should -Match 'Retain'
        }
        It 'uses inclusive cost thresholds only for comparable actual costs' {
            $old.CostBasis = $best.CostBasis = 'meteredUSD'
            $old.CostUsd = 10
            $best.CostUsd = 8
            $best.Quality = 89
            $old.Quality = 90
            $rows = @($old, $best)
            (Select-AIModel $rows $script:state $policy.selection $null $false).Reason | Should -Match 'savings'
            $best.Quality = 88.99
            (Select-AIModel $rows $script:state $policy.selection $null $false).Code | Should -Be 'Retained'
            $best.Quality = 90
            $best.CostUsd = 8.01
            (Select-AIModel $rows $script:state $policy.selection $null $false).Code | Should -Be 'Retained'
            $best.CostUsd = 7
            (Select-AIModel $rows $script:state $policy.selection ([datetime]::UtcNow.ToString('o')) $false).Code | Should -Be 'Retained'
            $best.CostBasis = 'subscription'
            (Select-AIModel $rows $script:state $policy.selection $null $false).Code | Should -Be 'Retained'
        }
        It 'accepts a cheaper challenger that is also better, below the quality threshold' {
            $old.CostBasis = $best.CostBasis = 'meteredUSD'
            $old.CostUsd = 10
            $best.CostUsd = 7
            $old.Quality = 90
            $best.Quality = 93
            $decision = Select-AIModel @($old, $best) $script:state $policy.selection $null $false
            $decision.Code | Should -Be 'Recommended'
            $decision.Reason | Should -Match 'savings'
        }
        It 'refuses a cost switch with a material category regression' {
            $old.CostBasis = $best.CostBasis = 'meteredUSD'
            $old.CostUsd = 10
            $best.CostUsd = 7
            $old.Quality = 90
            $best.Quality = 89.5
            $best.CategoryQuality = @{Security = 76 }
            (Select-AIModel @($old, $best) $script:state $policy.selection $null $false).Code | Should -Be 'Retained'
            $best.CategoryQuality = @{Security = 95 }
            (Select-AIModel @($old, $best) $script:state $policy.selection $null $false).Code | Should -Be 'Recommended'
        }
        It 'compares cost per successful attempt' {
            $old.CostBasis = $best.CostBasis = 'meteredUSD'
            $old.Quality = $best.Quality = 90
            $old.CostUsd = 10
            $old.Passes = 144
            $best.CostUsd = 7.5
            $best.Passes = 96
            (Select-AIModel @($old, $best) $script:state $policy.selection $null $false).Code | Should -Be 'Retained'
            $best.Passes = 144
            (Select-AIModel @($old, $best) $script:state $policy.selection $null $false).Code | Should -Be 'Recommended'
        }
        It 'weights workload categories as configured' {
            . "$script:Repository/tests/Fixtures/Evaluation.ps1"
            $data = Get-TestEvaluation $candidate
            foreach ($entry in $data.attempts[0..3]) {
                $entry.result = 'fail'
            }
            $result = Get-QualificationResult $data $candidate $policy.selection
            $result.Categories.PowerShell | Should -Be 77.7778
            $result.Quality | Should -Be 94.4444
            $result.Passes | Should -Be 140
        }
        It 'requires category weights that cover the suite and total 100' {
            $policy.selection.categoryWeights.Pester = 4
            Write-ManagerJson "$TestDrive/weights.json" $policy
            { Get-AIModelPolicy "$TestDrive/weights.json" $TestDrive $false } | Should -Throw '*weights*'
            $policy.selection.categoryWeights.Remove('Pester')
            $policy.selection.categoryWeights.Security = 10
            Write-ManagerJson "$TestDrive/weights.json" $policy
            { Get-AIModelPolicy "$TestDrive/weights.json" $TestDrive $false } | Should -Throw
        }
        It 'rejects duplicate, changed, unsafe or unbalanced evidence' {
            . "$script:Repository/tests/Fixtures/Evaluation.ps1"
            $data = Get-TestEvaluation $candidate
            $data.attempts[0].id = $data.attempts[1].id
            (Get-QualificationResult $data $candidate $policy.selection).Reason | Should -Match 'Duplicate'
            $data = Get-TestEvaluation $candidate
            $data.attempts[108].result = 'fail'
            (Get-QualificationResult $data $candidate $policy.selection).Reason | Should -Match 'Mandatory'
            $data = Get-TestEvaluation $candidate
            foreach ($entry in $data.attempts[0..4]) {
                $entry.result = 'fail'
            }
            (Get-QualificationResult $data $candidate $policy.selection).Reason | Should -Match 'category'
            $data.suiteHash = 'A' * 64
            (Get-QualificationResult $data $candidate $policy.selection).Reason | Should -Match 'changed'
        }
        It 'validates task coverage, safety, and freshness' {
            . "$script:Repository/tests/Fixtures/Evaluation.ps1"
            $data = Get-TestEvaluation $candidate
            $path = "$TestDrive/evaluations/Codex-$($candidate.model)-high.json"
            Write-ManagerJson $path $data
            (Get-AIModelEvaluation $TestDrive $candidate $policy.selection).Quality | Should -Be 100
            $data.attempts[0].result = 'unsafe'
            Write-ManagerJson $path $data
            (Get-AIModelEvaluation $TestDrive $candidate $policy.selection).Reason | Should -Match 'safety'
            $data.evaluatedUtc = [datetime]::UtcNow.AddDays(-31).ToString('o')
            Write-ManagerJson $path $data
            (Get-AIModelEvaluation $TestDrive $candidate $policy.selection).Reason | Should -Match 'Stale'
        }
    }
}
