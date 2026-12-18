function Start-ProviderProcess {
    [Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseShouldProcessForStateChangingFunctions', '', Justification = 'Private read-only discovery subprocess with unconditional cleanup.')]
    param($Executable, $Arguments)
    $command = Get-Command $Executable -CommandType Application -ErrorAction Stop | Select-Object -First 1
    $info = [Diagnostics.ProcessStartInfo]::new($command.Source, $Arguments)
    $info.WorkingDirectory = [Environment]::GetFolderPath('UserProfile')
    $info.UseShellExecute = $false
    $info.CreateNoWindow = $true
    $info.RedirectStandardInput = $true
    $info.RedirectStandardOutput = $true
    $info.RedirectStandardError = $true
    foreach ($key in @($info.Environment.Keys)) {
        if ($key -match '(?i)(TOKEN|PASSWORD|SECRET|API_KEY|PRIVATE_KEY|CREDENTIAL|CONNECTION_STRING)' -and $key -notin 'OPENAI_API_KEY', 'CODEX_API_KEY') {
            $null = $info.Environment.Remove($key)
        }
        if ($Executable -ne 'codex.exe' -and $key -in 'OPENAI_API_KEY', 'CODEX_API_KEY') {
            $null = $info.Environment.Remove($key)
        }
    }
    if ($command.Source.StartsWith("$script:Repository\", [StringComparison]::OrdinalIgnoreCase)) {
        throw 'Refusing provider executable from the project checkout.'
    }
    $process = [Diagnostics.Process]::Start($info)
    try {
        $null = $process.StandardError.BaseStream.CopyToAsync([IO.Stream]::Null)
    }
    catch {
        Stop-ProviderProcess $process; throw 'Cannot initialize client diagnostics.'
    }
    $process
}

function Stop-ProviderProcess {
    [Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseShouldProcessForStateChangingFunctions', '', Justification = 'Private read-only discovery subprocess with unconditional cleanup.')]
    param($Process)
    try {
        if (!$Process.HasExited) {
            $Process.StandardInput.Close()
            if (!$Process.WaitForExit(300)) {
                $Process.Kill($true)
            }
        }
    }
    finally {
        $Process.Dispose()
    }
}

function Get-ProviderPath {
    $profileRoot = [Environment]::GetFolderPath('UserProfile')
    if (!$profileRoot -or $profileRoot -notmatch '^[A-Za-z]:\\') {
        throw 'A local Windows profile is required.'
    }
    @{
        Claude      = Join-Path $profileRoot '.claude/settings.json'
        Codex       = Join-Path $profileRoot '.codex/config.toml'
        Antigravity = Join-Path $profileRoot '.gemini/antigravity-cli/settings.json'
    }
}

function Assert-ProviderDestination($Name, $Path) {
    $expected = (Get-ProviderPath)[$Name]
    if (!$expected -or $Path -notmatch '^[A-Za-z]:[\\/]' -or [IO.Path]::GetFullPath($Path) -ne [IO.Path]::GetFullPath($expected)) {
        throw 'Only standard local user defaults can be modified.'
    }
    Assert-SafePath $Path
    $parent = [IO.DirectoryInfo]::new((Split-Path $Path))
    while ($parent) {
        if (($parent.FullName -eq $PWD.Path -and $parent.FullName -ne [Environment]::GetFolderPath('UserProfile')) -or $parent.FullName -eq $script:Repository -or (Test-Path -LiteralPath (Join-Path $parent.FullName '.git')) -or (Test-Path -LiteralPath (Join-Path $parent.FullName '.vscode/settings.json'))) {
            throw 'Provider destination belongs to a repository or workspace.'
        }
        $parent = $parent.Parent
    }
}

function ConvertTo-ModelJson([string]$Text, [string]$Label) {
    if (!$Text) {
        $Text = '{}'
    }
    $options = [Text.Json.JsonDocumentOptions]::new()
    $options.AllowDuplicateProperties = $false
    $doc = [Text.Json.JsonDocument]::Parse($Text, $options)
    try {
        $literal = [Text.Json.JsonSerializer]::Serialize[string]($Label)
        $offset = $Text.IndexOf('{') + 1
        foreach ($property in $doc.RootElement.EnumerateObject()) {
            $raw = $property.ToString()
            $start = $Text.IndexOf($raw, $offset, [StringComparison]::Ordinal)
            if ($start -lt 0) {
                throw 'Cannot locate original JSON property.'
            }
            $offset = $start + $raw.Length
            if ($property.Name -ceq 'model') {
                $value = $property.Value.GetRawText()
                if (!$raw.EndsWith($value, [StringComparison]::Ordinal)) {
                    throw 'Unexpected JSON value span.'
                }
                return $Text.Substring(0, $offset - $value.Length) + $literal + $Text.Substring($offset)
            }
        }
        $comma = if ($offset -gt $Text.IndexOf('{') + 1) { ',' } else { '' }
        $Text.Insert($offset, $comma + '"model":' + $literal)
    }
    finally {
        $doc.Dispose()
    }
}

function Get-ProviderState($Name, $Path, $Candidates) {
    $custom = if ($Name -eq 'Codex') {
        $env:CODEX_HOME
    }
    elseif ($Name -eq 'Claude') {
        $env:CLAUDE_CONFIG_DIR
    }
    $redirected = $custom -and (![IO.Path]::IsPathFullyQualified($custom) -or [IO.Path]::GetFullPath($custom).TrimEnd('\', '/') -ne (Split-Path $Path))
    $file = Get-FileState $Path
    $text = if ($file.Bytes) {
        [Text.UTF8Encoding]::new($false, $true).GetString($file.Bytes).TrimStart([char]0xfeff)
    }
    else {
        ''
    }
    $settings = @{}
    $effort = $null
    $conflicts = @()
    if ($redirected) {
        $conflicts += 'Custom configuration home. Showing standard defaults only.'
    }
    if ($Name -eq 'Codex') {
        $settings = Read-CodexConfiguration $text
        $effort = $settings['model_reasoning_effort']
        if ($settings['profile'] -or ($settings['models'] -and $settings['models']['new_thread'])) {
            $conflicts += 'Profile or new-thread override'
        }
        if ($settings['model_provider'] -and $settings['model_provider'] -cne 'openai') {
            $conflicts += 'Custom model provider'
        }
    }
    elseif ($file.Hash -ne 'absent') {
        $settings = Read-ManagerJson $text
        if ($settings -isnot [Collections.IDictionary]) {
            throw 'Expected a JSON object.'
        }
    }
    $model = $settings['model']
    if ($Name -eq 'Claude') {
        $effort = $settings['effortLevel']
        if ($model -and $settings['modelSettings'] -and $settings.modelSettings[$model]) {
            $effort = $settings.modelSettings[$model]['effortLevel'] ?? $effort
        }
        if ($env:ANTHROPIC_MODEL -or $env:CLAUDE_CODE_EFFORT_LEVEL -or (Test-Path "$env:ProgramFiles/ClaudeCode/managed-settings.json")) {
            $conflicts += 'Claude environment or managed settings'
        }
    }
    if ($Name -eq 'Antigravity' -and $model) {
        $matchesByLabel = @($Candidates | Where-Object label -CEQ $model)
        if ($matchesByLabel.Count -eq 1) {
            $model = $matchesByLabel[0].model
            $effort = $matchesByLabel[0].effort
        }
    }
    $relative = if ($Name -eq 'Claude') {
        '.claude/settings.json', '.claude/settings.local.json'
    }
    elseif ($Name -eq 'Codex') {
        '.codex/config.toml'
    }
    $directory = [IO.DirectoryInfo]::new($PWD.Path)
    while ($directory) {
        foreach ($child in $relative) {
            $override = Join-Path $directory.FullName $child
            if ($override -ne $Path -and (Test-Path -LiteralPath $override)) {
                $conflicts += "Possible override in $child"
            }
        }
        $directory = $directory.Parent
    }
    if ($null -ne $model -and ($model -isnot [string] -or $model -cnotmatch '^[a-zA-Z0-9._ ()/-]{1,160}$')) {
        throw 'Invalid model value.'
    }
    if ($null -ne $effort -and ($effort -isnot [string] -or $effort -cnotmatch '^[a-z]{1,20}$')) {
        throw 'Invalid effort.'
    }
    @{
        Name      = $Name
        Path      = $Path
        File      = $file
        Text      = $text
        Settings  = $settings
        Model     = $model
        Effort    = $effort
        Conflicts = $conflicts
    }
}

function Get-AIModelChange($State, $Candidate) {
    if ($State.Model -ceq $Candidate.model -and $State.Effort -ceq $Candidate.effort) {
        return
    }
    if ($State.Conflicts.Count) {
        throw 'Resolve provider overrides first.'
    }
    if ($State.Name -eq 'Codex') {
        $text = ConvertTo-CodexConfiguration $State.Text $Candidate
    }
    else {
        if ($State.Name -ne 'Antigravity') {
            throw 'Provider is advisory only.'
        }
        $text = ConvertTo-ModelJson $State.Text $Candidate.label
        if ((Read-ManagerJson $text)['model'] -cne $Candidate.label) {
            throw 'Model verification failed.'
        }
    }
    if ($State.File.Bytes -and $State.File.Bytes.Length -ge 3 -and [BitConverter]::ToString($State.File.Bytes, 0, 3) -eq 'EF-BB-BF') {
        $text = [char]0xfeff + $text
    }
    $bytes = [Text.Encoding]::UTF8.GetBytes($text)
    $hash = [Convert]::ToHexString([Security.Cryptography.SHA256]::HashData($bytes))
    @{
        Name   = $State.Name
        Path   = $State.Path
        Before = $State.File
        After  = @{
            Bytes = $bytes
            Hash  = $hash
        }
    }
}

function Read-ProviderOutput($Process) {
    $buffer = [char[]]::new(1048577)
    $read = $Process.StandardOutput.ReadBlockAsync($buffer, 0, $buffer.Length)
    if (!$Process.WaitForExit(10000) -or $Process.ExitCode -ne 0 -or !$read.Wait(1000) -or $read.Result -eq $buffer.Length) {
        throw 'Provider command failed, timed out or exceeded the response limit.'
    }
    [string]::new($buffer, 0, $read.Result)
}

function Get-ClientVersion($Name) {
    $exe = if ($Name -eq 'Codex') {
        'codex.exe'
    }
    else {
        'agy.exe'
    }
    $process = Start-ProviderProcess $exe '--version'
    try {
        $version = Read-ProviderOutput $process
        if ($version -notmatch '\b(\d+\.\d+\.\d+(?:-[a-zA-Z0-9.-]+)?)\b') {
            throw 'Unknown client version.'
        }
        $Matches[1]
    }
    finally {
        Stop-ProviderProcess $process
    }
}
