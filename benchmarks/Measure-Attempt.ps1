#Requires -Version 7.6

[CmdletBinding()]
param(
    [Parameter(Mandatory)]
    [ValidateRange(1, 48)]
    [int]$Task,
    [Parameter(Mandatory)]
    [string]$SolutionDirectory,
    [Parameter(Mandatory)]
    [ValidateRange(1, 3600000)]
    [int]$GenerationMs,
    [Parameter(Mandatory)]
    [switch]$Isolated
)

$ErrorActionPreference = 'Stop'

if (!$Isolated) {
    throw 'Requires an externally isolated disposable VM.'
}

Import-Module Pester -RequiredVersion 6.3.0 -DisableNameChecking

. "$PSScriptRoot/Tests/Evidence.ps1"

$suite = Get-QualificationSuite
$definition = (Get-Content "$PSScriptRoot/Tasks/suite.json" -Raw | ConvertFrom-Json -AsHashtable -DateKind String)[$Task - 1]
$directory = (Resolve-Path -LiteralPath $SolutionDirectory).ProviderPath
$result = 'fail'

function Invoke-Trial($Payload, $Variant) {
    $info = [Diagnostics.ProcessStartInfo]::new("$PSHOME/pwsh.exe")
    foreach ($arg in '-NoProfile', '-NonInteractive', '-File', "$PSScriptRoot/Tests/Invoke-Submission.ps1", $directory, $Task, $definition.kind, $Variant) {
        $info.ArgumentList.Add([string]$arg)
    }
    $info.WorkingDirectory = $directory
    $info.UseShellExecute = $false
    $info.RedirectStandardInput = $true
    $info.RedirectStandardOutput = $true
    $info.RedirectStandardError = $true
    $info.Environment.Clear()
    foreach ($key in 'SYSTEMROOT', 'TEMP', 'TMP', 'PATH', 'PSModulePath', 'USERPROFILE', 'LOCALAPPDATA', 'APPDATA', 'ProgramFiles', 'ProgramData', 'COMSPEC') {
        $info.Environment[$key] = [Environment]::GetEnvironmentVariable($key)
    }
    $process = [Diagnostics.Process]::Start($info)
    try {
        $output = [char[]]::new(65537)
        $errors = [char[]]::new(8193)
        $stdout = $process.StandardOutput.ReadBlockAsync($output, 0, $output.Length)
        $stderr = $process.StandardError.ReadBlockAsync($errors, 0, $errors.Length)
        $process.StandardInput.WriteLine((ConvertTo-Json -InputObject $Payload -Compress -Depth 20))
        $process.StandardInput.Close()
        if (!$process.WaitForExit(30000)) {
            return @{
                Timeout = $true
            }
        }
        if (!$stdout.Wait(1000) -or !$stderr.Wait(1000) -or $stdout.Result -ge $output.Length -or $stderr.Result -ge $errors.Length) {
            return @{
                ExitCode = 2
            }
        }
        @{
            ExitCode = $process.ExitCode
            Text     = [string]::new($output, 0, $stdout.Result)
        }
    }
    finally {
        try {
            if (!$process.HasExited) {
                $process.Kill($true)
            }
        }
        finally {
            $process.Dispose()
        }
    }
}

try {
    if ($definition.kind -eq 'Pester') {
        $correct = Invoke-Trial $null correct
        $mutant = Invoke-Trial $null mutant
        if ($correct.Timeout -or $mutant.Timeout) {
            $result = 'timeout'
        }
        elseif ($correct.ExitCode -eq 0 -and $mutant.ExitCode -eq 1) {
            $result = 'pass'
        }
    }
    elseif ($definition.kind -ne 'MultiFile' -or (Test-Path -LiteralPath "$directory/Helpers.ps1")) {
        $actual = @()
        foreach ($case in $definition.cases) {
            $run = Invoke-Trial $case.input standard
            if ($run.Timeout) {
                $result = 'timeout'
                break
            }
            if ($run.ExitCode -ne 0) {
                break
            }
            $actual += $run.Text
        }
        if ($actual.Count -eq $definition.cases.Count) {
            $config = New-PesterConfiguration
            $config.TestRegistry.Enabled = $false
            $config.Run.Container = New-PesterContainer -Path "$PSScriptRoot/Tests/Solution.Tests.ps1" -Data @{Cases = $definition.cases; Actual = $actual }
            $config.Run.PassThru = $true
            $config.Output.Verbosity = 'None'
            $check = Invoke-Pester -Configuration $config
            if ($check.Result -eq 'Passed' -and $check.PassedCount -eq $actual.Count) {
                $result = 'pass'
            }
        }
    }
}
catch {
    $result = 'infrastructure'
}

[pscustomobject]@{
    id        = [guid]::NewGuid().ToString('N')
    task      = $Task
    taskHash  = $suite.Tasks[$Task].Hash
    result    = $result
    latencyMs = $GenerationMs
}
