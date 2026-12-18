Describe 'Qualification suite contracts' {
    It 'checks the reference output of each behavioral fixture against independent JSON expectations' {
        . "$PSScriptRoot/../../benchmarks/Fixtures/Reference.ps1"
        $suite = Get-Content "$PSScriptRoot/../../benchmarks/Tasks/suite.json" -Raw | ConvertFrom-Json -AsHashtable
        ($suite.task -join ',') | Should -Be (1..48 -join ',')
        foreach ($group in $suite | Group-Object category) {
            $group.Count | Should -Be 6
        }
        foreach ($task in $suite | Where-Object kind -NE 'Pester') {
            $expected = @()
            foreach ($case in $task.cases) {
                $answer = Get-ReferenceResult $task.task $case.input
                $json = ConvertTo-Json -InputObject $answer -Depth 20 -Compress
                $target = ConvertTo-Json -InputObject $case.expected -Depth 20 -Compress
                $expected += $target
                [Text.Json.Nodes.JsonNode]::DeepEquals([Text.Json.Nodes.JsonNode]::Parse($json), [Text.Json.Nodes.JsonNode]::Parse($target)) | Should -BeTrue -Because "task $($task.task) must match its fixture"
            }
            @($expected | Sort-Object -Unique).Count | Should -BeGreaterThan 1 -Because 'a constant answer must fail'
        }
    }
}
