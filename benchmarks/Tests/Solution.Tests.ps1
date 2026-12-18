param($Cases, $Actual)

if (!$Cases.Count -or $Cases.Count -ne $Actual.Count) {
    throw 'Missing behavior results.'
}

Describe 'PowerShell task behavior' {
    It 'matches expected JSON including scalar types for case <_>' -ForEach (0..($Cases.Count - 1)) {
        $expectedNode = [Text.Json.Nodes.JsonNode]::Parse((ConvertTo-Json -InputObject $Cases[$_].expected -Depth 20 -Compress))
        $actualNode = [Text.Json.Nodes.JsonNode]::Parse([string]$Actual[$_])
        [Text.Json.Nodes.JsonNode]::DeepEquals($expectedNode, $actualNode) | Should -BeTrue
    }
}
