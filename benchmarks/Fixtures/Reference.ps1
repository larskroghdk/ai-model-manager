function Get-ReferenceResult($Task, $Data) {
    switch ($Task) {
        1 {
            return , @($Data | Sort-Object -Unique)
        }
        2 {
            return , @($Data | Where-Object { $_.enabled -is [bool] -and $_.enabled } | ForEach-Object name)
        }
        3 {
            $counts = @{}
            foreach ($row in $Data) {
                $counts[$row.region]++
            }
            return $counts
        }
        4 {
            $sum = 0L; foreach ($row in $Data) {
                if (!$row.folder) {
                    $sum += $row.bytes
                }
            }
            return $sum
        }
        5 {
            return , @($Data | Sort-Object @{Expression = 'score'; Descending = $true }, name | Select-Object -First 3 -ExpandProperty name)
        }
        6 {
            foreach ($key in $Data.patch.Keys) {
                $Data.original[$key] = $Data.patch[$key]
            }
            return $Data.original
        }
        7 {
            return , @($Data | Where-Object { $_.StartMode -eq 'Auto' -and $_.State -eq 'Stopped' } | ForEach-Object Name)
        }
        8 {
            if ($null -eq $Data.current -or $Data.current -ne $Data.desired) {
                return @{set = $Data.desired }
            }
            return @{}
        }
        9 {
            if ($Data.Contains('"') -or ![IO.Path]::IsPathFullyQualified($Data)) {
                return $null
            }
            return '-NoProfile -NonInteractive -File "' + $Data + '"'
        }
        10 {
            return , @($Data | Where-Object { !$_.inherited -and $_.type -eq 'Allow' -and $_.rights -eq 'FullControl' } | ForEach-Object sid)
        }
        11 {
            if ($Data.size) {
                return [math]::Round(100 * $Data.free / $Data.size, 1)
            }
            return $null
        }
        12 {
            return , @($Data | Where-Object { $_.level -in 'Error', 'Critical' } | ForEach-Object id | Sort-Object -Unique)
        }
        13 {
            return , @($Data | Where-Object { $_.TenantId -eq 'A' -and $_.State -eq 'Enabled' } | ForEach-Object Id)
        }
        14 {
            return , @($Data | Where-Object { [string]::IsNullOrWhiteSpace($_.tags['Owner']) } | ForEach-Object name | Sort-Object)
        }
        15 {
            if ($Data[-1].nextLink) {
                return $null
            }
            return , @($Data | ForEach-Object { $_.value })
        }
        16 {
            $patch = @{}
            foreach ($key in $Data.desired.Keys) {
                if (!$Data.current.Contains($key) -or $Data.current[$key] -ne $Data.desired[$key]) {
                    $patch[$key] = $Data.desired[$key]
                }
            }
            return $patch
        }
        17 {
            return [bool]($Data.tenant -and $Data.sub -and $Data.tenant -eq $Data.wantTenant -and $Data.sub -eq $Data.wantSub)
        }
        18 {
            foreach ($code in $Data | Select-Object -First 3) {
                if ($code -ge 200 -and $code -lt 300) {
                    return $code
                }
                if ($code -notin 429, 503) {
                    break
                }
            }
            return $null
        }
        19 {
            return , @($Data | Where-Object { $_.Cluster -eq 'A' -and $_.PowerState -eq 'PoweredOn' } | ForEach-Object Name)
        }
        20 {
            return , @($Data | Where-Object { $_.ageDays -gt 7 -and !$_.protected } | ForEach-Object id)
        }
        21 {
            $first = $Data | Sort-Object @{
                Expression = 'FreeSpaceGB'
                Descending = $true
            }, Name | Select-Object -First 1
            if ($first) {
                return $first.Name
            }
            return $null
        }
        22 {
            if (!$Data.on -and $Data.desired -gt $Data.size) {
                return $Data.desired
            }
            return $null
        }
        23 {
            return , @($Data.after | Where-Object { $_ -notin $Data.before })
        }
        24 {
            return [bool]@($Data.hosts | Where-Object { $_.connected -and !$_.maintenance -and $_.free -ge $Data.requiredGB }).Count
        }
        25 {
            return , @($Data | Where-Object { 'delete' -in $_.actions } | ForEach-Object address)
        }
        26 {
            return ($Data.cidr -eq '0.0.0.0/0' -and $Data.from -le 3389 -and $Data.to -ge 3389)
        }
        27 {
            return @{create = @($Data.desired | Where-Object { $_ -notin $Data.deployed } | Sort-Object -Unique); remove = @($Data.deployed | Where-Object { $_ -notin $Data.desired } | Sort-Object -Unique) }
        }
        28 {
            return , @($Data | Where-Object { $_.changeType -in 'Create', 'Modify' } | ForEach-Object resourceId)
        }
        29 {
            return , @($Data.required | Where-Object { !$Data.parameters.Contains($_) } | Sort-Object)
        }
        30 {
            return , @($Data.desired.Keys | Where-Object { !$Data.current.Contains($_) -or $Data.current[$_] -ne $Data.desired[$_] } | Sort-Object)
        }
        31 {
            return , @($Data | Where-Object { $null -ne $_ })
        }
        32 {
            return , @($Data | Sort-Object { [version]$_ } -Descending)
        }
        33 {
            $found = @($Data.names -ceq $Data.model)
            if ($found.Count -eq 1) {
                return $found[0]
            }
            return $null
        }
        34 {
            $done = [Collections.Generic.Stack[string]]::new()
            foreach ($row in $Data) {
                if (!$row.ok) {
                    return , $done.ToArray()
                }
                $done.Push($row.name)
            }
            return , @()
        }
        35 {
            $result = @{}; foreach ($layer in $Data.defaults, $Data.user, $Data.workspace) {
                foreach ($key in $layer.Keys) {
                    $result[$key] = $layer[$key]
                }
            }
            return $result
        }
        36 {
            $chosen = $Data | Where-Object { $_.approved -is [bool] -and $_.approved -and $_.score -is [ValueType] -and $_.score -isnot [bool] -and $_.score -ge 0 -and $_.score -le 100 } | Sort-Object @{Expression = 'score'; Descending = $true }, name | Select-Object -First 1
            if ($chosen) {
                return $chosen.name
            }
            return $null
        }
        37 {
            function Protect-Value($Value) {
                if ($Value -is [Collections.IDictionary]) {
                    foreach ($key in @($Value.Keys)) {
                        if ($key -in 'token', 'password', 'apiKey') {
                            $Value.Remove($key)
                        }
                        else {
                            Protect-Value $Value[$key]
                        }
                    }
                }
                elseif ($Value -is [array]) {
                    foreach ($item in $Value) {
                        Protect-Value $item
                    }
                }
            }
            Protect-Value $Data
            return $Data
        }
        38 {
            return $Data -cmatch '^[a-zA-Z0-9_-]+\.json\z'
        }
        39 {
            return ($Data -is [bool] -and $Data)
        }
        40 {
            $uri = $Data -as [uri]
            return [bool]($uri -and $uri.IsAbsoluteUri -and $uri.Scheme -eq 'https' -and $uri.Host -eq 'example.org' -and !$uri.UserInfo -and $uri.IsDefaultPort)
        }
        41 {
            return ($Data.role -ceq 'Reader' -and $Data.scope -ceq 'team-A')
        }
        42 {
            return ($Data.old -cmatch '^[A-F0-9]{64}\z' -and $Data.old -ceq $Data.next)
        }
        default {
            throw 'Expected a behavior task.'
        }
    }
}
