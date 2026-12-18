function Get-AntigravityAvailability($Candidates) {
    $process = Start-ProviderProcess agy.exe models
    try {
        $lines = (Read-ProviderOutput $process) -split '\r?\n'
        foreach ($candidate in $Candidates) {
            $id = [regex]::Escape($candidate.model)
            $label = [regex]::Escape($candidate.label)
            if (@($lines -cmatch "^\s*$id\s+$label\s*$").Count -eq 1) {
                Get-CandidateId $candidate
            }
        }
    }
    finally {
        Stop-ProviderProcess $process
    }
}
