function Invoke-StateRetention($Root, $Retention) {
    foreach ($directory in 'reports', 'backups') {
        $path = "$Root/$directory"
        Assert-SafePath $path
        if (!(Test-Path -LiteralPath $path)) {
            continue
        }
        $items = @(Get-ChildItem -LiteralPath $path | Where-Object BaseName -CMatch '^\d{8}T\d{6}Z-[a-f0-9]{8}$' | Sort-Object Name -Descending)
        $now = [datetime]::UtcNow
        if ($directory -eq 'reports') {
            foreach ($item in $items) {
                if ($item.Extension -eq '.json' -and !$item.PSIsContainer -and $item.LastWriteTimeUtc -lt $now.AddDays(-$Retention.reportDays)) {
                    Assert-SafePath $item.FullName
                    [IO.File]::Delete($item.FullName)
                }
            }
        }
        else {
            foreach ($item in $items | Where-Object PSIsContainer | Select-Object -Skip 5) {
                if ($item.LastWriteTimeUtc -ge $now.AddDays(-$Retention.backupDays)) {
                    continue
                }
                Assert-SafePath $item.FullName
                $journal = "$Root/transactions/$($item.Name).json"
                Assert-SafePath $journal
                if (!(Test-Path -LiteralPath $journal)) {
                    continue
                }
                $record = Read-ManagerJson (Get-Content -LiteralPath $journal -Raw)
                if ($record.status -notin 'committed', 'recovered', 'reverted', 'preparing') {
                    continue
                }
                if ($record.id -cne $item.Name) {
                    continue
                }
                $files = @(Get-ChildItem -LiteralPath $item.FullName -Force)
                if (@($files | Where-Object { $_.PSIsContainer -or $_.Name -cnotmatch '^(manifest\.json|(Claude|Codex|Antigravity)\.(bak|displaced|replaced))$' }).Count) {
                    continue
                }
                foreach ($file in $files) {
                    Assert-SafePath $file.FullName
                }
                foreach ($file in $files) {
                    [IO.File]::Delete($file.FullName)
                }
                [IO.Directory]::Delete($item.FullName)
                [IO.File]::Delete($journal)
            }
        }
    }
}

function Get-EditorOverride {
    foreach ($path in "$env:APPDATA/Code/User/settings.json", "$PWD/.vscode/settings.json") {
        if (Test-Path -LiteralPath $path) {
            try {
                $options = [Text.Json.JsonDocumentOptions]::new()
                $options.AllowTrailingCommas = $true
                $options.CommentHandling = 'Skip'
                $options.AllowDuplicateProperties = $false
                $doc = [Text.Json.JsonDocument]::Parse([string](Get-Content -LiteralPath $path -Raw), $options)
                try {
                    foreach ($property in $doc.RootElement.EnumerateObject()) {
                        if ($property.Name -in 'chat.defaultModel', 'inlineChat.defaultModel') {
                            $scope = if ($path -like '*Code/User/*') {
                                'user'
                            }
                            else {
                                'workspace'
                            }
                            "Configured $($property.Name) in $scope settings. Effective session selection unknown."
                        }
                    }
                }
                finally {
                    $doc.Dispose()
                }
            }
            catch {
                'VS Code settings could not be inspected. Effective overrides unknown.'
            }
        }
    }
}

function Get-BackupInventory($Root, $Paths) {
    $directory = "$Root/backups"
    Assert-SafePath $directory
    if (!(Test-Path -LiteralPath $directory)) {
        return
    }
    foreach ($folder in Get-ChildItem -LiteralPath $directory -Directory | Sort-Object Name -Descending) {
        $id = $folder.Name
        if ($id -cnotmatch '^\d{8}T\d{6}Z-[a-f0-9]{8}$') {
            continue
        }
        $status = 'LegacyOrIncomplete'
        $check = 'Unverified'
        $names = @()
        try {
            $path = "$Root/transactions/$id.json"
            Assert-SafePath $path
            if (Test-Path -LiteralPath $path) {
                $record = Read-ManagerJson (Get-Content -LiteralPath $path -Raw)
                if ($record.status -in 'preparing', 'prepared', 'applying', 'configurationVerified', 'pending', 'committed', 'recoveryRequired', 'reverting', 'reverted', 'recovered') {
                    $status = $record.status
                }
                $names = @($record['providers'] | Where-Object { $_ -in $Paths.Keys })
                $null = @(Get-RestoreChange $Root $id $Paths)
                $check = 'Verified'
            }
        }
        catch {
            $check = if ($_.Exception.Message -like 'Later edits*') {
                'Conflict'
            }
            else {
                'Inspect manually'
            }
        }
        [pscustomobject]@{
            BackupId   = $id
            CreatedUtc = $folder.CreationTimeUtc
            Providers  = $names
            Status     = $status
            Integrity  = $check
        }
    }
}
