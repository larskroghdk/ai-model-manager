function Get-TextDigest([string]$Text) {
    $bytes = [Text.Encoding]::UTF8.GetBytes($Text.Replace("`r`n", "`n"))
    [Convert]::ToHexString([Security.Cryptography.SHA256]::HashData($bytes))
}

function Get-QualificationSuite {
    $source = Get-Content -LiteralPath "$PSScriptRoot/../Tasks/suite.json" -Raw
    $tests = foreach ($file in 'Solution.Tests.ps1', 'Invoke-Submission.ps1', '../Measure-Attempt.ps1') {
        Get-TextDigest (Get-Content -LiteralPath "$PSScriptRoot/$file" -Raw)
    }
    $testHash = Get-TextDigest ($tests -join '|')
    $tasks = ConvertFrom-Json $source -AsHashtable -DateKind String
    $map = @{}
    foreach ($task in $tasks) {
        if ($map.ContainsKey([int]$task.task)) {
            throw 'Duplicate task identifier.'
        }
        $map[[int]$task.task] = @{
            Category  = $task.category
            Mandatory = $task.mandatory
            Hash      = Get-TextDigest ($testHash + (ConvertTo-Json $task -Depth 20 -Compress))
        }
    }
    @{
        Hash  = Get-TextDigest ($testHash + $source)
        Tasks = $map
    }
}
