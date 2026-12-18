#Requires -Version 7.6

[CmdletBinding()]
param()

$ErrorActionPreference = 'Stop'

Import-Module PSScriptAnalyzer -RequiredVersion 1.25.0
Import-Module Pester -RequiredVersion 6.3.0
Import-Module "$PSScriptRoot/src/AIModelManager" -Force

$tracked = @(git -C $PSScriptRoot ls-files --cached --others --exclude-standard -- '*.ps1' '*.psm1' '*.psd1')
if ($LASTEXITCODE -or !$tracked.Count) {
    throw 'Cannot list repository files with git.'
}
$files = @($tracked | ForEach-Object { Get-Item -LiteralPath (Join-Path $PSScriptRoot $_) })
$functions = @{}
$commands = @{}
foreach ($file in $files) {
    $errors = $null
    $tree = [Management.Automation.Language.Parser]::ParseFile($file.FullName, [ref]$null, [ref]$errors)
    if ($file.FullName -like "$PSScriptRoot\src\*" -or $file.DirectoryName -eq $PSScriptRoot) {
        foreach ($node in $tree.FindAll({ param($n) $n -is [Management.Automation.Language.FunctionDefinitionAst] }, $true)) {
            $functions[$node.Name] = $true
        }
        foreach ($node in $tree.FindAll({ param($n) $n -is [Management.Automation.Language.CommandAst] }, $true)) {
            $name = $node.GetCommandName()
            if ($name) {
                $commands[$name] = "$($file.Name) line $($node.Extent.StartLineNumber)"
            }
        }
    }
    if ($errors) {
        throw "Parse failed for $($file.Name): $errors"
    }
}
$external = 'Get-Secret', 'Get-SecretInfo', 'Test-SecretVault', 'Get-QualificationSuite', 'Get-TextDigest'
foreach ($name in $commands.Keys) {
    if (!$functions.ContainsKey($name) -and $name -notin $external -and !(Get-Command $name -ErrorAction SilentlyContinue)) {
        throw "Unresolved command $name in $($commands[$name])."
    }
}
foreach ($document in Get-ChildItem "$PSScriptRoot/.vscode", "$PSScriptRoot/schemas" -Filter '*.json') {
    if (!(Test-Json -LiteralPath $document.FullName)) {
        throw "Invalid JSON in $($document.Name)"
    }
}
$issues = @(foreach ($file in $files) {
        Invoke-ScriptAnalyzer -Path $file.FullName -Settings "$PSScriptRoot/PSScriptAnalyzerSettings.psd1"
    })
if ($issues.Count) {
    $issues | Format-Table ScriptName, Line, RuleName, Message -Wrap
    throw 'Static analysis failed.'
}
$wrapper = (Get-Command "$PSScriptRoot/Update-AIModels.ps1").Parameters
$manager = (Get-Command Invoke-AIModelManager).Parameters
foreach ($parameter in $manager.Keys) {
    if ($parameter -eq 'ValidatePolicy') {
        continue
    }
    if (!$wrapper.ContainsKey($parameter) -or $manager[$parameter].ParameterType -ne $wrapper[$parameter].ParameterType) {
        throw "Script and module parameter mismatch for $parameter."
    }
}

$null = Invoke-AIModelManager -ValidatePolicy "$PSScriptRoot/policy.json"
$null = Test-ModuleManifest "$PSScriptRoot/src/AIModelManager/AIModelManager.psd1"
if (!(Test-Json -Path "$PSScriptRoot/policy.json" -SchemaFile "$PSScriptRoot/schemas/policy.schema.json")) {
    throw 'Invalid policy.'
}
$null = New-Item -ItemType Directory -Path "$PSScriptRoot/TestResults" -Force
foreach ($suite in 'Unit', 'Integration') {
    $config = New-PesterConfiguration
    $config.TestRegistry.Enabled = $false
    $config.Run.Path = "$PSScriptRoot/tests/$suite"
    $config.Run.PassThru = $true
    $config.TestResult.Enabled = $true
    $config.TestResult.OutputPath = "$PSScriptRoot/TestResults/$suite.xml"
    $result = Invoke-Pester -Configuration $config
    if ($result.Result -ne 'Passed' -or !$result.PassedCount -or $result.SkippedCount -or $result.NotRunCount) {
        throw "$suite checks failed."
    }
}
