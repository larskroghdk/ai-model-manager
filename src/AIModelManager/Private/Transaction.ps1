function Assert-SafePath($Path) {
    if ($Path -notmatch '^[a-zA-Z]:[\\/]' -or $Path.Substring(2).Contains(':')) { throw 'Expected a local filesystem path.' }
    $item = [IO.FileInfo]::new([IO.Path]::GetFullPath($Path))
    while ($item) {
        if ([int]$item.Attributes -ne -1 -and ($item.Attributes -band [IO.FileAttributes]::ReparsePoint)) {
            throw 'Refusing a redirected path.'
        }
        $item = if ($item -is [IO.FileInfo]) {
            $item.Directory
        }
        else {
            $item.Parent
        }
    }
}

function Initialize-ManagerRoot($Root) {
    Assert-SafePath $Root
    $directory = [IO.DirectoryInfo]::new($Root)
    $sid = [Security.Principal.WindowsIdentity]::GetCurrent().User
    if (!$directory.Exists) {
        $security = [Security.AccessControl.DirectorySecurity]::new()
        $security.SetOwner($sid)
        $security.SetAccessRuleProtection($true, $false)
        $security.AddAccessRule([Security.AccessControl.FileSystemAccessRule]::new($sid, 'FullControl', 'ContainerInherit,ObjectInherit', 'None', 'Allow'))
        [IO.FileSystemAclExtensions]::Create($directory, $security)
    }
    $acl = [IO.FileSystemAclExtensions]::GetAccessControl($directory, 'Access,Owner')
    if ($acl.GetOwner([Security.Principal.SecurityIdentifier]) -ne $sid) {
        throw 'Unexpected state directory owner.'
    }
    $rules = @($acl.GetAccessRules($true, $true, [Security.Principal.SecurityIdentifier]))
    if ($acl.AreAccessRulesProtected -and $rules.Count -eq 1 -and $rules[0].IdentityReference -eq $sid -and $rules[0].AccessControlType -eq 'Allow' -and $rules[0].FileSystemRights -eq 'FullControl' -and $rules[0].InheritanceFlags -eq 'ContainerInherit,ObjectInherit') {
        return
    }
    $acl.SetAccessRuleProtection($true, $false)
    foreach ($rule in $acl.GetAccessRules($true, $false, [Security.Principal.SecurityIdentifier])) {
        $acl.RemoveAccessRuleSpecific($rule)
    }
    $acl.AddAccessRule([Security.AccessControl.FileSystemAccessRule]::new($sid, 'FullControl', 'ContainerInherit,ObjectInherit', 'None', 'Allow'))
    [IO.FileSystemAclExtensions]::SetAccessControl($directory, $acl)
}

function Get-FileState($Path) {
    Assert-SafePath $Path
    if (Test-Path -LiteralPath $Path) {
        if ([IO.FileInfo]::new($Path).Length -gt 32MB) {
            throw 'File exceeds the 32 MiB configuration limit.'
        }
        $bytes = [IO.File]::ReadAllBytes($Path)
        return @{
            Hash  = [Convert]::ToHexString([Security.Cryptography.SHA256]::HashData($bytes))
            Bytes = $bytes
        }
    }
    @{
        Hash  = 'absent'
        Bytes = $null
    }
}

function Write-ManagerFile($Path, [byte[]]$Bytes, $Expected, $Displaced) {
    Assert-SafePath $Path
    $directory = Split-Path -Path $Path
    $null = [IO.Directory]::CreateDirectory($directory)
    $temporary = Join-Path $directory ([IO.Path]::GetRandomFileName())
    try {
        if ($null -ne $Bytes) {
            $security = [Security.AccessControl.FileSecurity]::new()
            $security.SetAccessRuleProtection($true, $false)
            $sid = [Security.Principal.WindowsIdentity]::GetCurrent().User
            $security.AddAccessRule([Security.AccessControl.FileSystemAccessRule]::new($sid, 'FullControl', 'Allow'))
            $stream = [IO.FileSystemAclExtensions]::Create([IO.FileInfo]::new($temporary), 'CreateNew', 'Write', 'None', 4096, 'None', $security)
            try {
                $stream.Write($Bytes)
                $stream.Flush($true)
            }
            finally {
                $stream.Dispose()
            }
        }
        $current = (Get-FileState $Path).Hash
        if ($Expected -and $current -cne $Expected) {
            throw 'Concurrent modification detected.'
        }
        if ($Displaced) { Assert-SafePath $Displaced }
        if ($null -eq $Bytes) {
            if (!$Displaced) {
                throw 'Deletion requires a recovery destination.'
            }
            [IO.File]::Move($Path, $Displaced)
        }
        elseif ($current -eq 'absent') {
            [IO.File]::Move($temporary, $Path)
        }
        else {
            if ($Displaced) {
                [IO.File]::Replace($temporary, $Path, $Displaced)
            }
            else {
                [IO.File]::Replace($temporary, $Path, [NullString]::Value)
            }
        }
    }
    finally {
        [IO.File]::Delete($temporary)
    }
}

function Write-ManagerJson($Path, $Data) {
    $json = ConvertTo-Json -InputObject $Data -Depth 40 -WarningAction Stop
    Write-ManagerFile $Path ([Text.Encoding]::UTF8.GetBytes($json))
}

function Get-RestoreChange($Root, $Id, $Paths) {
    if ($Id -cnotmatch '^\d{8}T\d{6}Z-[a-f0-9]{8}\z') {
        throw 'Invalid backup ID.'
    }
    $folder = "$Root/backups/$Id"
    Assert-SafePath "$folder/manifest.json"
    $journalPath = "$Root/transactions/$Id.json"
    Assert-SafePath $journalPath
    if (!(Test-Path -LiteralPath $journalPath)) {
        throw 'Missing journal or legacy backup. Inspect manually.'
    }
    $record = Read-ManagerJson (Get-Content -LiteralPath $journalPath -Raw)
    $snapshot = Get-FileState "$folder/manifest.json"
    if ($record.id -cne $Id -or $record.manifestHash -cne $snapshot.Hash -or $record.status -notin 'committed', 'pending', 'prepared', 'applying', 'configurationVerified', 'reverting', 'recoveryRequired') {
        throw 'Manifest integrity or transaction status check failed.'
    }
    $manifest = Read-ManagerJson ([Text.Encoding]::UTF8.GetString($snapshot.Bytes))
    if ($manifest.version -ne 1 -or $manifest.id -cne $Id -or $manifest.entries -isnot [Collections.IDictionary] -or (!$manifest.entries.Count -and $record['operation'] -ne 'restore')) {
        throw 'Invalid or legacy backup. Inspect manually.'
    }
    foreach ($name in $manifest.entries.Keys) {
        if ($name -cnotin $Paths.Keys -or $name -eq 'Copilot') {
            throw 'Unexpected backup provider.'
        }
        $entry = $manifest.entries[$name]
        foreach ($hash in @($entry.before, $entry.after)) {
            if ($hash -isnot [string] -or $hash -cnotmatch '^(absent|[A-F0-9]{64})\z') {
                throw 'Invalid file fingerprint.'
            }
        }
        $path = $Paths[$name]
        Assert-ProviderDestination $name $path
        if (Test-Path -LiteralPath "$folder/$name.displaced") {
            $saved = Get-FileState "$folder/$name.displaced"
            if ($saved.Hash -cne $entry.before) {
                throw 'Preserved external change. Reconcile displaced file manually.'
            }
        }
        if ($entry.destination -cne $path) {
            throw 'Provider location changed.'
        }
        $backup = Get-FileState "$folder/$name.bak"
        if ($backup.Hash -cne $entry.before) {
            throw "Invalid backup for $name."
        }
        $replacedPath = "$folder/$name.replaced"
        if ((Test-Path -LiteralPath $replacedPath) -and (Get-FileState $replacedPath).Hash -cne $entry.after) {
            throw 'Unexpected replacement retained during rollback. Inspect manually.'
        }
        $current = Get-FileState $path
        if ($current.Hash -ceq $entry.before) {
            continue
        }
        if ($current.Hash -cne $entry.after) {
            throw "Later edits detected for $name."
        }
        @{
            Name   = $name
            Path   = $path
            Before = $current
            After  = $backup
        }
    }
}

function Get-SwitchHistory($Root) {
    $path = "$Root/state.json"
    Assert-SafePath $path
    if (!(Test-Path -LiteralPath $path)) {
        return @{}
    }
    $history = Read-ManagerJson (Get-Content -LiteralPath $path -Raw)
    if ($history -isnot [Collections.IDictionary]) {
        throw 'Invalid switch history.'
    }
    foreach ($key in $history.Keys) {
        if ($key -notin 'Claude', 'Codex', 'Antigravity') {
            throw 'Unknown switch history entry.'
        }
        $null = [datetimeoffset]::Parse($history[$key])
    }
    $history
}

function Invoke-ConfigurationTransaction($Root, $Changes, $Id, $RestoreId) {
    $folder = "$Root/backups/$Id"
    $journal = "$Root/transactions/$Id.json"
    if ((Test-Path -LiteralPath $folder) -or (Test-Path -LiteralPath $journal)) {
        throw 'Transaction ID already exists.'
    }
    $previous = Get-SwitchHistory $Root
    $next = @{} + $previous
    if ($RestoreId) {
        $source = Read-ManagerJson (Get-Content -LiteralPath "$Root/transactions/$RestoreId.json" -Raw)
        if ($source.Contains('previous')) {
            foreach ($key in $source['providers']) {
                if ($source.previous.Contains($key)) {
                    $next[$key] = $source.previous[$key]
                }
                else {
                    $next.Remove($key)
                }
            }
        }
    }
    foreach ($change in $Changes) {
        Assert-ProviderDestination $change.Name $change.Path
        if ((Get-FileState $change.Path).Hash -cne $change.Before.Hash) {
            throw 'Concurrent edit detected before preparation. No writes applied.'
        }
    }
    Initialize-ManagerRoot "$Root/backups"
    Initialize-ManagerRoot $folder
    Write-ManagerJson $journal @{
        id     = $Id
        status = 'preparing'
    }
    $manifest = @{
        version    = 1
        id         = $Id
        createdUtc = [datetime]::UtcNow.ToString('o')
        entries    = @{}
    }
    foreach ($change in $Changes) {
        $name = $change.Name
        $next[$name] = $manifest.createdUtc
        $original = $change.Before
        $file = "$folder/$name.bak"
        if ($original.Hash -ne 'absent') {
            Write-ManagerFile $file $original.Bytes absent
        }
        if ((Get-FileState $file).Hash -cne $original.Hash) {
            throw "Backup verification failed for $name."
        }
        $manifest.entries[$name] = @{
            before      = $original.Hash
            after       = $change.After.Hash
            destination = $change.Path
        }
    }
    Write-ManagerJson "$folder/manifest.json" $manifest
    $record = @{
        status       = 'prepared'
        operation    = if ($RestoreId) { 'restore' } else { 'apply' }
        restoreId    = $RestoreId
        providers    = @($Changes | ForEach-Object Name)
        previous     = $previous
        next         = $next
        id           = $Id
        manifestHash = (Get-FileState "$folder/manifest.json").Hash
    }
    Write-ManagerJson $journal $record
    $written = [Collections.Generic.Stack[object]]::new()
    $unresolved = @()
    try {
        $record.status = 'applying'
        Write-ManagerJson $journal $record
        foreach ($change in $Changes) {
            Assert-ProviderDestination $change.Name $change.Path
            $displaced = "$folder/$($change.Name).displaced"
            Write-ManagerFile $change.Path $change.After.Bytes $change.Before.Hash $displaced
            if ($change.Before.Hash -ne 'absent') {
                if ((Get-FileState $displaced).Hash -cne $change.Before.Hash) {
                    $unresolved += $change.Name
                    throw 'A concurrent edit was preserved.'
                }
            }
            $written.Push($change)
            if ((Get-FileState $change.Path).Hash -cne $change.After.Hash) {
                throw 'Verification failed.'
            }
        }
        foreach ($change in $Changes) {
            if ((Get-FileState $change.Path).Hash -cne $change.After.Hash) {
                throw 'Client changed configuration during commit.'
            }
        }
        $record.status = 'configurationVerified'
        Write-ManagerJson $journal $record
        Write-ManagerJson "$Root/state.json" $next
        $record.status = 'committed'
        Write-ManagerJson $journal $record
    }
    catch {
        $record.status = 'reverting'
        try {
            Write-ManagerJson $journal $record
        }
        catch {
            Write-Warning 'Recovery journal update failed. Inspect the pending operation.'
        }
        foreach ($change in $written) {
            try {
                Assert-ProviderDestination $change.Name $change.Path
                $replaced = "$folder/$($change.Name).replaced"
                Write-ManagerFile $change.Path $change.Before.Bytes $change.After.Hash $replaced
                if ($change.After.Hash -ne 'absent' -and (Get-FileState $replaced).Hash -cne $change.After.Hash) {
                    throw 'A concurrent edit was preserved during recovery.'
                }
                Assert-RecoveredFile $change.Path $change.Before.Hash
            }
            catch {
                $unresolved += $change.Name
            }
        }
        try {
            Write-ManagerJson "$Root/state.json" $previous
        }
        catch {
            $unresolved += 'history'
        }
        if ($unresolved.Count) {
            $record.status = 'recoveryRequired'
            Write-ManagerJson $journal $record
            Write-ManagerFailure 5 "Recovery required for $($unresolved -join ', '). Backup $Id."
        }
        $record.status = 'reverted'
        Write-ManagerJson $journal $record
        Write-ManagerFailure 4 "Update failed. Completed writes reverted. Backup $Id."
    }
}

function Assert-RecoveredFile($Path, $Expected) {
    if ((Get-FileState $Path).Hash -cne $Expected) {
        throw 'Recovery failed.'
    }
}

function Get-PendingTransaction($Root) {
    Assert-SafePath "$Root/transactions"
    if (Test-Path -LiteralPath "$Root/transactions") {
        foreach ($file in Get-ChildItem -LiteralPath "$Root/transactions" -Filter '*.json' -File) {
            Assert-SafePath $file.FullName
            $record = Read-ManagerJson (Get-Content -LiteralPath $file.FullName -Raw)
            if ($file.BaseName -cnotmatch '^\d{8}T\d{6}Z-[a-f0-9]{8}\z') {
                throw 'Invalid journal identifier.'
            }
            if ($record.status -notin 'committed', 'reverted', 'recovered', 'preparing') {
                $file.BaseName
            }
        }
    }
}
