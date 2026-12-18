# This entry point runs only in the disposable worker.
param(
    [string]$Directory,
    [int]$Task,
    [string]$Kind,
    [string]$Variant
)

$ErrorActionPreference = 'Stop'

if ($Kind -eq 'Module') {
    Import-Module "$Directory/Solution.psm1" -Force
    $payload = ConvertFrom-Json -InputObject ([Console]::ReadLine()) -AsHashtable -NoEnumerate -DateKind String
    $answer = Invoke-Task -Data $payload
    ConvertTo-Json -InputObject $answer -Depth 20 -Compress
    return
}
if ($Kind -eq 'Pester') {
    Import-Module Pester -RequiredVersion 6.3.0
    $env:BENCHMARK_TASK = $Task
    if ($Variant -notin 'correct', 'mutant') {
        throw 'Invalid fixture variant.'
    }
    if ($Variant -eq 'correct') {
        function global:Invoke-Task($Value) {
            switch ([int]$env:BENCHMARK_TASK) {
                43 {
                    $Value -is [int] -and $Value -ge 1 -and $Value -le 5
                }
                44 {
                    $Value -is [bool] -and $Value
                }
                45 {
                    if ($null -eq $Value) {
                        throw 'missing'
                    }
                    $Value
                }
                46 {
                    , @($Value | Sort-Object -Unique)
                }
                47 {
                    $Value -ceq 'Admin'
                }
                48 {
                    [int]$Value * 2
                }
            }
        }
    }
    else {
        function global:Invoke-Task($Value) {
            switch ([int]$env:BENCHMARK_TASK) {
                43 {
                    $Value -ge 1 -and $Value -lt 5
                }
                44 {
                    [bool]$Value
                }
                45 {
                    $Value
                }
                46 {
                    , @($Value | Sort-Object)
                }
                47 {
                    $Value -eq 'Admin'
                }
                48 {
                    [math]::Abs([int]$Value) * 2
                }
            }
        }
    }
    $config = New-PesterConfiguration
    $config.TestRegistry.Enabled = $false
    $config.Run.Path = "$Directory/Solution.Tests.ps1"
    $config.Run.PassThru = $true
    $config.Output.Verbosity = 'None'
    $result = Invoke-Pester -Configuration $config
    if ($result.FailedContainersCount -or $result.FailedBlocksCount -or !$result.TotalCount -or $result.SkippedCount) {
        exit 2
    }
    if ($result.FailedCount) {
        exit 1
    }
    exit 0
}
& "$Directory/Solution.ps1"
