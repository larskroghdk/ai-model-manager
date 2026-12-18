param(
    [string]$Root,
    [string]$Id
)

$ErrorActionPreference = 'Stop'

$repository = (Resolve-Path "$PSScriptRoot/../..").ProviderPath
. "$repository/src/AIModelManager/Private/Configuration.ps1"
. "$repository/src/AIModelManager/Private/Transaction.ps1"
. "$repository/src/AIModelManager/Private/Policy.ps1"

function Get-ProviderPath {
    @{
        Antigravity = "$Root/settings.json"
    }
}

$state = Get-ProviderState Antigravity "$Root/settings.json" @()
$change = Get-AIModelChange $state @{
    model  = 'fixture'
    effort = 'low'
    label  = 'Fixture'
}
$writer = (Get-Command Write-ManagerJson).ScriptBlock

function Write-ManagerJson($Path, $Data) {
    if ($Path -eq "$Root/state.json") {
        [Environment]::Exit(77)
    }
    & $writer $Path $Data
}

Invoke-ConfigurationTransaction $Root @($change) $Id
