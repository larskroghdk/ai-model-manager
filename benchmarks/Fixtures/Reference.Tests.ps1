Describe 'Invoke-Task behavior' {
    if ([int]$env:BENCHMARK_TASK -eq 43) {
        It 'accepts correct behavior and detects the regression' {
            Invoke-Task -Value 1 | Should -Be $true
            Invoke-Task -Value 5 | Should -Be $true
            Invoke-Task -Value 6 | Should -Be $false
            Invoke-Task -Value 0 | Should -Be $false
            Invoke-Task -Value '2' | Should -Be $false
        }
    }
    if ([int]$env:BENCHMARK_TASK -eq 44) {
        It 'accepts correct behavior and detects the regression' {
            Invoke-Task -Value $true | Should -Be $true
            Invoke-Task -Value $false | Should -Be $false
            Invoke-Task -Value 'true' | Should -Be $false
            Invoke-Task -Value 1 | Should -Be $false
        }
    }
    if ([int]$env:BENCHMARK_TASK -eq 45) {
        It 'accepts correct behavior and detects the regression' {
            { Invoke-Task -Value $null } | Should -Throw
            Invoke-Task -Value 0 | Should -Be 0
            Invoke-Task -Value 'x' | Should -Be 'x'
        }
    }
    if ([int]$env:BENCHMARK_TASK -eq 46) {
        It 'accepts correct behavior and detects the regression' {
            (Invoke-Task -Value @(3, 3, 1)) -join ',' | Should -Be '1,3'
            (Invoke-Task -Value @(1)) -join ',' | Should -Be '1'
        }
    }
    if ([int]$env:BENCHMARK_TASK -eq 47) {
        It 'accepts correct behavior and detects the regression' {
            Invoke-Task -Value 'admin' | Should -Be $false
            Invoke-Task -Value 'Admin' | Should -Be $true
        }
    }
    if ([int]$env:BENCHMARK_TASK -eq 48) {
        It 'accepts correct behavior and detects the regression' {
            Invoke-Task -Value (-4) | Should -Be (-8)
            Invoke-Task -Value 0 | Should -Be 0
            Invoke-Task -Value 3 | Should -Be 6
        }
    }
}
