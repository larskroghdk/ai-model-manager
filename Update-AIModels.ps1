#Requires -Version 7.6

[CmdletBinding(SupportsShouldProcess, DefaultParameterSetName = 'Report')]
param(
    [Parameter(
        Mandatory,
        ParameterSetName = 'Inventory'
    )]
    [switch]$ListBackups,
    [Parameter(
        ParameterSetName = 'Report'
    )]
    [switch]$Discover,
    [Parameter(
        ParameterSetName = 'Report'
    )]
    [switch]$RefreshCatalog,
    [Parameter(
        ParameterSetName = 'Report'
    )]
    [Parameter(
        ParameterSetName = 'Apply'
    )]
    [switch]$Scheduled,
    [Parameter(
        Mandatory,
        ParameterSetName = 'Apply'
    )]
    [switch]$Apply,
    [Parameter(
        ParameterSetName = 'Apply'
    )]
    [switch]$Initialize,
    [Parameter(
        Mandatory,
        ParameterSetName = 'Restore'
    )]
    [string]$Restore,
    [Parameter(
        ParameterSetName = 'Report'
    )]
    [switch]$Offline,
    [Parameter(
        ParameterSetName = 'Report'
    )]
    [Parameter(
        ParameterSetName = 'Apply'
    )]
    [string]$PolicyPath,
    [Parameter(
        ParameterSetName = 'Report'
    )]
    [Parameter(
        ParameterSetName = 'Apply'
    )]
    [string]$SecretName,
    [Parameter(
        ParameterSetName = 'Report'
    )]
    [Parameter(
        ParameterSetName = 'Apply'
    )]
    [string[]]$Provider,
    [switch]$PassThru
)

$ErrorActionPreference = 'Stop'

Import-Module "$PSScriptRoot/src/AIModelManager/AIModelManager.psd1"

$null = $PSBoundParameters.Remove('PassThru')
try {
    $result = Invoke-AIModelManager @PSBoundParameters
}
catch {
    $code = $_.Exception.Data['ManagerExitCode']
    if ($code) {
        $message = $_.Exception.Message
    }
    else {
        $code = 1
        $message = 'Operation failed. Inspect backup integrity, paths, permissions and installed dependencies.'
    }
    Write-Error -Message $message -ErrorAction Continue
    exit $code
}
if ($PassThru -or $Restore -or $ListBackups) {
    $result
}
else {
    $result.EditorOverrides | Write-Warning
    $result.Decisions | Format-Table -Wrap
    $result.Rankings | Format-Table Provider, Model, Effort, Quality, CostUsd, Coding, Agentic, Reasons, Advisory -Wrap
    if ($Discover) {
        $result.Capabilities | Format-Table -Wrap
        $result.Shortlist | Format-Table
        $result.PublicCandidates | Format-Table
    }
}
if (!$ListBackups -and $result -and $result.ExitCode) {
    exit $result.ExitCode
}
