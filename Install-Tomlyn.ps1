#Requires -Version 7.6

[CmdletBinding()]
param()

$ErrorActionPreference = 'Stop'

$root = Join-Path $PSScriptRoot '.tools'
$destination = "$root/tomlyn/lib/net10.0/Tomlyn.dll"
$hash = '8666F6CA981C550971D38C88E54665296BD8C0CE8ABD5C58B5EA464AF82EBC67'

. "$PSScriptRoot/src/AIModelManager/Private/Transaction.ps1"

Assert-SafePath $destination
if ((Get-FileState $destination).Hash -ceq $hash) {
    return
}

$null = [IO.Directory]::CreateDirectory($root)
$archive = Join-Path $root ([IO.Path]::GetRandomFileName())
try {
    Invoke-WebRequest -Uri 'https://api.nuget.org/v3-flatcontainer/tomlyn/2.11.2/tomlyn.2.11.2.nupkg' -OutFile $archive -ConnectionTimeoutSeconds 30 -OperationTimeoutSeconds 90
    if ((Get-FileHash -LiteralPath $archive).Hash -cne '3C51D60F104C71F278532F03BF04D19AD65D05D6DBD5C3D5F3BA05BEF5545241') {
        throw 'Tomlyn package checksum mismatch.'
    }
    $zip = [IO.Compression.ZipFile]::OpenRead($archive)
    try {
        $entry = $zip.GetEntry('lib/net10.0/Tomlyn.dll')
        if (!$entry -or $entry.Length -gt 8MB) {
            throw 'Unexpected Tomlyn package.'
        }
        $bytes = [byte[]]::new($entry.Length)
        $stream = $entry.Open()
        try {
            $stream.ReadExactly($bytes)
        }
        finally {
            $stream.Dispose()
        }
    }
    finally {
        $zip.Dispose()
    }
    if ([Convert]::ToHexString([Security.Cryptography.SHA256]::HashData($bytes)) -cne $hash) {
        throw 'Invalid Tomlyn assembly.'
    }
    Write-ManagerFile $destination $bytes
}
finally {
    [IO.File]::Delete($archive)
}
