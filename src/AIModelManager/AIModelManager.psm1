#Requires -Version 7.6

Set-StrictMode -Version 3.0

$script:Repository = [IO.Path]::GetFullPath("$PSScriptRoot/../..")
foreach ($file in 'Policy', 'Benchmarks', 'ModelSelection', 'Configuration', 'Transaction', 'Reporting', 'Planning') {
    . "$PSScriptRoot/Private/$file.ps1"
}
foreach ($file in 'Claude', 'Codex', 'Antigravity', 'Copilot') {
    . "$PSScriptRoot/Providers/$file.ps1"
}

. "$script:Repository/benchmarks/Tests/Evidence.ps1"
$script:TomlynLoaded = $false
$script:QualificationSuite = $null

function Invoke-AIModelManager {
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
            ParameterSetName = 'Validation'
        )]
        [string]$ValidatePolicy,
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
        [ValidatePattern('^\d{8}T\d{6}Z-[a-f0-9]{8}$')]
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
        [ValidateSet(
            'Claude',
            'Codex',
            'Antigravity',
            'Copilot'
        )]
        [string[]]$Provider
    )

    $ErrorActionPreference = 'Stop'

    $root = Join-Path $env:LOCALAPPDATA 'AIModelManager'
    if ($ValidatePolicy) {
        return Get-AIModelPolicy $ValidatePolicy $root $true
    }
    if ($RefreshCatalog -and ($Offline -or $WhatIfPreference)) {
        Write-ManagerFailure 2 'Refresh requires online reporting.'
    }
    if ($Scheduled -and ($Initialize -or $Discover)) {
        Write-ManagerFailure 2 'Discovery and initialization are interactive only.'
    }
    $paths = Get-ProviderPath
    $stamp = [datetime]::UtcNow.ToString('yyyyMMddTHHmmssZ') + '-' + [guid]::NewGuid().ToString('N').Substring(0, 8)
    $persist = !$WhatIfPreference
    $lock = $null
    if ($ListBackups) {
        return Get-BackupInventory $root $paths
    }
    if (!$Restore) {
        $policy = Get-AIModelPolicy $PolicyPath $root $Apply
        if ($Apply -and $Scheduled -and $policy.benchmarks.artificialAnalysis.enabled -and !$SecretName) {
            Write-ManagerFailure 3 'Scheduled updates blocked. A named vault credential is required for online catalog retrieval.'
        }
    }
    if ($Initialize -and (!$Apply -or !$Provider -or $Provider.Count -ne 1)) {
        Write-ManagerFailure 2 'Use -Initialize with -Apply and one provider.'
    }
    try {
        Assert-SafePath $root
        if ($persist) {
            Initialize-ManagerRoot $root
            Assert-SafePath "$root/manager.lock"
            try {
                $lock = [IO.File]::Open("$root/manager.lock", 'OpenOrCreate', 'ReadWrite', 'None')
            }
            catch {
                Write-ManagerFailure 1 'Manager state is locked or inaccessible.'
            }
        }
        $pending = @(Get-PendingTransaction $root)
        if ($pending.Count -and $Restore -cnotin $pending) {
            Write-ManagerFailure 5 "Recovery required. Inspect backup and run -Restore $($pending -join ', ')."
        }
        if ($Restore) {
            try {
                $changes = @(Get-RestoreChange $root $Restore $paths)
            }
            catch {
                Write-ManagerFailure 5 "Restore refused. Inspect integrity, destinations and newer edits for backup $Restore."
            }
            if ($PSCmdlet.ShouldProcess($Restore, "Restore $($changes.Count) configurations")) {
                if ($changes.Count -or $Restore -in $pending) {
                    Invoke-ConfigurationTransaction $root $changes $stamp $Restore
                }
                if ($Restore -in $pending) {
                    $old = Read-ManagerJson (Get-Content -LiteralPath "$root/transactions/$Restore.json" -Raw)
                    $old.status = 'recovered'
                    Write-ManagerJson "$root/transactions/$Restore.json" $old
                }
                [pscustomobject]@{
                    Status   = 'Restored'
                    ExitCode = 0
                    Restored = $Restore
                    BackupId = if ($changes.Count) { $stamp }
                    Note     = if ($changes.Count) { 'Switch cooldown restarted. Set approved to false for the rolled-back candidate to prevent re-selection.' }
                }
            }
            return
        }
        $options = $policy.benchmarks.artificialAnalysis
        try {
            $index = Get-BenchmarkIndex $root $options ($Offline -or !$persist) $persist $SecretName $RefreshCatalog
        }
        catch {
            Write-Warning 'Invalid advisory catalog. Check the cache and refresh online.'
            $index = @{}
        }
        $plan = Get-ModelPlan $root $policy $paths $Provider $index $Offline (!$persist) $Initialize $Discover
        $report = $plan.Report
        $changes = $plan.Changes
        $reportPath = "$root/reports/$stamp.json"
        if ($options.enabled -and !$index.Count -and !$Offline -and $persist) {
            $report.Status = 'Degraded'
            $report.ExitCode = 6
        }
        if ($Apply -and $plan.Blocked -and $persist) {
            $report.Status = 'Blocked'
            $report.ExitCode = 3
            Write-ManagerJson $reportPath $report
            Write-ManagerFailure 3 "Application blocked. Review decisions in report $stamp."
        }
        if ($Apply -and $changes.Count -and $PSCmdlet.ShouldProcess(($changes.Name -join ', '), 'Apply verified user defaults')) {
            if ($Scheduled) {
                foreach ($change in $changes) {
                    $client = $report.Capabilities | Where-Object Provider -EQ $change.Name
                    $clientProcess = if ($change.Name -eq 'Codex') { 'codex' } else { 'agy' }
                    if (Get-Process -Name $clientProcess -ErrorAction SilentlyContinue) {
                        Write-ManagerFailure 3 'Scheduled application blocked. Close the active client first.'
                    }
                    if (!$policy['scheduledClients'] -or !$client.Version -or $policy.scheduledClients[$change.Name] -cne $client.Version) {
                        Write-ManagerFailure 3 'Scheduled application blocked. Confirm the installed version in a controlled client first.'
                    }
                }
            }
            Invoke-ConfigurationTransaction $root $changes $stamp
            $report.BackupId = $stamp
            $report.Status = 'Committed'
            Write-Information "Committed backup $stamp" -InformationAction Continue
        }
        if ($persist) {
            try {
                Write-ManagerJson $reportPath $report
                Invoke-StateRetention $root $policy.retention
            }
            catch {
                $report.ExitCode = 6
                if (!$report.BackupId) { $report.Status = 'Degraded' }
                Write-Warning "Report publication or retention failed. Operation status $($report.Status). Backup $($report.BackupId)."
            }
        }
        [pscustomobject]$report
    }
    finally {
        if ($lock) {
            $lock.Dispose()
        }
    }
}
