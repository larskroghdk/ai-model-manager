#Requires -Version 7.6

[CmdletBinding(SupportsShouldProcess)]
param(
    [Parameter(Mandatory)]
    [string]$ResultsPath,
    [string]$PolicyPath,
    [switch]$Force
)

$ErrorActionPreference = 'Stop'

$repository = Split-Path $PSScriptRoot

Import-Module "$repository/src/AIModelManager"

$root = "$env:LOCALAPPDATA/AIModelManager"
if (!$PolicyPath) {
    $PolicyPath = if (Test-Path -LiteralPath "$root/policy.json") {
        "$root/policy.json"
    }
    else {
        "$repository/policy.json"
    }
}
$policy = Invoke-AIModelManager -ValidatePolicy $PolicyPath
. "$PSScriptRoot/Tests/Evidence.ps1"
. "$repository/src/AIModelManager/Private/Policy.ps1"
. "$repository/src/AIModelManager/Private/Benchmarks.ps1"
. "$repository/src/AIModelManager/Private/Transaction.ps1"
$script:QualificationSuite = Get-QualificationSuite
$data = Read-ManagerJson (Get-Content -LiteralPath (Join-Path $ResultsPath 'session.json') -Raw)
$data.attempts = @(foreach ($file in Get-ChildItem -LiteralPath $ResultsPath -Filter 'attempt-*.json' -File | Sort-Object Name) {
        Read-ManagerJson (Get-Content -LiteralPath $file.FullName -Raw)
    })
if (!$data.Contains('suiteHash')) {
    $data.suiteHash = $script:QualificationSuite.Hash
}
$json = ConvertTo-Json -InputObject $data -Depth 10
if (!(Test-Json -Json $json -SchemaFile "$repository/schemas/evaluation.schema.json")) {
    throw 'Invalid session or attempts.'
}
$candidate = $policy.candidates | Where-Object { (Get-CandidateId $_) -ceq (Get-CandidateId $data) }
if (!$candidate) {
    throw 'Pair not in policy.'
}
$result = Get-QualificationResult $data $candidate $policy.selection
if (!$result.Contains('Quality')) {
    throw $result.Reason
}
$path = "$root/evaluations/$($data.provider)-$($data.model)-$($data.effort).json"
Assert-SafePath $path
if ((Test-Path -LiteralPath $path) -and !$Force) {
    throw 'Existing evidence. Review before replacing with -Force.'
}

if ($PSCmdlet.ShouldProcess($path, 'Publish evaluation evidence')) {
    Initialize-ManagerRoot $root
    Initialize-ManagerRoot "$root/evaluations"
    $lock = [IO.File]::Open("$root/manager.lock", 'OpenOrCreate', 'ReadWrite', 'None')
    try {
        if ($Force) {
            Write-ManagerJson $path $data
        }
        else {
            Write-ManagerFile $path ([Text.Encoding]::UTF8.GetBytes($json)) absent
        }
    }
    finally {
        $lock.Dispose()
    }
}

[pscustomobject]$result
