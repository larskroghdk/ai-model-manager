function Read-CodexConfiguration($Text) {
    $dll = "$script:Repository/.tools/tomlyn/lib/net10.0/Tomlyn.dll"
    if (!$script:TomlynLoaded) {
        if (!(Test-Path -LiteralPath $dll) -or (Get-FileHash -LiteralPath $dll).Hash -cne '8666F6CA981C550971D38C88E54665296BD8C0CE8ABD5C58B5EA464AF82EBC67') {
            throw 'Run Install-Tomlyn.ps1.'
        }
        Add-Type -LiteralPath $dll
        if ([Tomlyn.TomlSerializer].Assembly.Location -ne [IO.Path]::GetFullPath($dll)) {
            throw 'Unexpected Tomlyn assembly.'
        }
        $script:TomlynLoaded = $true
    }
    $table = [Tomlyn.TomlSerializer]::Deserialize[Tomlyn.Model.TomlTable]([string]$Text)
    return , $table
}

function ConvertTo-CodexConfiguration($Text, $Candidate) {
    $table = Read-CodexConfiguration $Text
    $document = [Tomlyn.Parsing.SyntaxParser]::ParseStrict([string]$Text)
    if ($document.ToString() -cne $Text) {
        throw 'TOML round trip failed.'
    }
    $values = [ordered]@{
        model                  = $Candidate.model
        model_reasoning_effort = $Candidate.effort
    }
    $prefix = ''
    $newline = if ($Text.Contains([Environment]::NewLine)) {
        [Environment]::NewLine
    }
    else {
        [char]10
    }
    foreach ($key in $values.Keys) {
        $literal = ConvertTo-Json $values[$key] -Compress
        if (!$table.ContainsKey($key)) {
            $prefix += "$key = $literal$newline"
            continue
        }
        foreach ($pair in $document.KeyValues) {
            if (@($pair.Key.DotKeys).Count -eq 0 -and $pair.Key.Key.ToString().Trim().Trim([char]34, [char]39) -ceq $key) {
                if ($pair.Value.Kind -ne 'String') {
                    throw 'Expected a TOML string.'
                }
                $pair.Value.Token.Text = $literal
            }
        }
    }
    $result = $prefix + $document.ToString()
    $verified = Read-CodexConfiguration $result
    foreach ($key in $values.Keys) {
        if ($verified[$key] -cne $values[$key]) {
            throw 'TOML verification failed.'
        }
    }
    $result
}

function Invoke-CodexRequest($Process, $Id, $Method, $Parameters, $Deadline) {
    $request = @{
        id     = $Id
        method = $Method
        params = $Parameters
    }
    $Process.StandardInput.WriteLine((ConvertTo-Json $request -Compress -Depth 6))
    while ([datetime]::UtcNow -lt $Deadline) {
        $line = Read-CodexLine $Process.StandardOutput $Deadline
        if (!$line) {
            break
        }
        $reply = ConvertFrom-Json $line -AsHashtable
        if ($reply['id'] -eq $Id -and !$reply['method']) {
            if ($reply['error']) {
                throw 'Codex request rejected.'
            }
            return $reply.result
        }
    }
    throw 'Codex discovery timed out.'
}

function Get-CodexAvailability {
    $process = Start-ProviderProcess codex.exe 'app-server'
    try {
        $deadline = [datetime]::UtcNow.AddSeconds(20)
        $null = Invoke-CodexRequest $process 1 initialize @{ clientInfo = @{ name = 'ai_model_manager'; version = '0.3.0' } } $deadline
        $process.StandardInput.WriteLine('{"method":"initialized"}')
        $account = Invoke-CodexRequest $process 2 'account/read' @{ refreshToken = $false } $deadline
        if (!$account.account -or $account.account.type -notin 'chatgpt', 'apiKey') {
            throw 'No signed-in Codex account.'
        }
        $page = @{limit = 100; includeHidden = $false }
        $id = 3
        do {
            $result = Invoke-CodexRequest $process $id 'model/list' $page $deadline
            foreach ($model in $result.data) {
                foreach ($level in $model.supportedReasoningEfforts) {
                    "Codex/$($model.model)/$($level.reasoningEffort)"
                }
            }
            $page.cursor = $result['nextCursor']
            if ($page.cursor -and $id -ge 52) {
                throw 'Codex pagination limit exceeded.'
            }
            $id++
        } while ($page.cursor)
    }
    finally {
        Stop-ProviderProcess $process
    }
}

function Read-CodexLine($Reader, $Deadline) {
    $line = [Text.StringBuilder]::new()
    $buffer = [char[]]::new(1)
    while ($line.Length -lt 1048576) {
        $remaining = $Deadline - [datetime]::UtcNow
        if ($remaining.TotalMilliseconds -le 0) {
            break
        }
        $n = $Reader.ReadAsync($buffer, 0, 1).WaitAsync($remaining).GetAwaiter().GetResult()
        if (!$n) {
            break
        }
        if ($buffer[0] -eq [char]10) {
            return $line.ToString()
        }
        $null = $line.Append($buffer[0])
    }
    throw 'Incomplete or oversized Codex response.'
}
