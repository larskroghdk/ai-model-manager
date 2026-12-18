#Requires -Version 7.6

[CmdletBinding(SupportsShouldProcess)]
param(
    [switch]$Apply,
    [datetime]$At = [datetime]::Today.AddHours(8),
    [ValidatePattern('^[a-zA-Z0-9._-]+$')]
    [string]$SecretName,
    [string]$PolicyPath = "$env:LOCALAPPDATA/AIModelManager/policy.json"
)

$ErrorActionPreference = 'Stop'

$executable = (Get-Process -Id $PID).Path
if ([IO.Path]::GetFileName($executable) -ne 'pwsh.exe') {
    throw 'Register the task from pwsh.exe.'
}

$entry = (Resolve-Path -LiteralPath "$PSScriptRoot/Update-AIModels.ps1").ProviderPath
if (!(Test-Path -LiteralPath $PolicyPath -PathType Leaf)) {
    if ($Apply -or $PSBoundParameters.ContainsKey('PolicyPath')) {
        throw 'Scheduled application requires an explicit user policy.'
    }
    $PolicyPath = "$PSScriptRoot/policy.json"
}
$policy = (Resolve-Path -LiteralPath $PolicyPath).ProviderPath

Import-Module "$PSScriptRoot/src/AIModelManager/AIModelManager.psd1"

$data = Invoke-AIModelManager -ValidatePolicy $policy
if ($Apply -and $data.benchmarks.artificialAnalysis.enabled -and !$SecretName) {
    throw 'Configure -SecretName or disable the advisory catalog for scheduled updates.'
}
if ($SecretName) {
    $secrets = @(Get-SecretInfo -Name $SecretName -ErrorAction Stop)
    if ($secrets.Count -ne 1 -or !(Test-SecretVault -Name $secrets[0].VaultName -ErrorAction Stop)) {
        throw 'Provide a unique secret in an accessible vault.'
    }
}

$taskName = 'AIModelManager'
$owner = [Security.Principal.WindowsIdentity]::GetCurrent()
$existing = Get-ScheduledTask -TaskPath '\' | Where-Object TaskName -EQ $taskName
$command = '-NoProfile -NonInteractive -File "' + $entry + '"'
if ($existing -and ($existing.Principal.UserId -notin $owner.Name, $owner.User.Value -or @($existing.Actions).Count -ne 1 -or $existing.Actions[0].Execute -ne $executable -or !$existing.Actions[0].Arguments.StartsWith($command, [StringComparison]::OrdinalIgnoreCase))) {
    throw 'Existing task belongs to another account, executable or installation.'
}
foreach ($target in $entry, $policy, $executable, $PSScriptRoot) {
    if ($target -notmatch '^[A-Za-z]:\\' -or (Get-Item -LiteralPath $target).Attributes -band [IO.FileAttributes]::ReparsePoint) {
        throw 'Scheduled paths must be local and unredirected.'
    }
    $rules = (Get-Acl -LiteralPath $target).GetAccessRules($true, $true, [Security.Principal.SecurityIdentifier])
    foreach ($rule in $rules) {
        if ($rule.AccessControlType -eq 'Allow' -and $rule.IdentityReference.Value -in 'S-1-1-0', 'S-1-5-11', 'S-1-5-32-545' -and ($rule.FileSystemRights -band [Security.AccessControl.FileSystemRights]::WriteData)) {
            throw 'Scheduled code or policy is writable by other users.'
        }
    }
}
$arguments = $command + ' -Scheduled -PolicyPath "' + $policy + '"'
if ($Apply) {
    if ($policy.StartsWith("$PSScriptRoot\", [StringComparison]::OrdinalIgnoreCase)) {
        throw 'Scheduled application requires a private policy outside the checkout.'
    }
    if (!$data['scheduledClients'] -or !$data.scheduledClients.Count) {
        throw 'Scheduled application requires locally qualified client versions.'
    }
    $arguments += ' -Apply'
}
if ($SecretName) {
    $arguments += " -SecretName $SecretName"
}
if ($PSCmdlet.ShouldProcess($taskName, "Register daily task at $($At.ToShortTimeString())")) {
    $action = New-ScheduledTaskAction -Execute $executable -Argument $arguments -WorkingDirectory $PSScriptRoot
    $trigger = New-ScheduledTaskTrigger -Daily -At $At
    $principal = New-ScheduledTaskPrincipal -UserId $owner.Name -LogonType Interactive -RunLevel Limited
    $settings = New-ScheduledTaskSettingsSet -StartWhenAvailable -MultipleInstances IgnoreNew -ExecutionTimeLimit (New-TimeSpan -Minutes 15)
    Register-ScheduledTask -TaskName $taskName -TaskPath '\' -Action $action -Trigger $trigger -Principal $principal -Settings $settings -Force:([bool]$existing)
}
