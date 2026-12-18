function Get-TestEvaluation($Candidate) {
    $suite = Get-QualificationSuite
    @{
        provider         = $Candidate.provider
        model            = $Candidate.model
        effort           = $Candidate.effort
        suiteVersion     = 2
        suiteHash        = $suite.Hash
        psVersion        = '7.6.10'
        agentVersion     = '0.1.1'
        environment      = 'isolated'
        mode             = 'VSCode'
        startedUtc       = [datetime]::UtcNow.AddMinutes(-60).ToString('o')
        evaluatedUtc     = [datetime]::UtcNow.ToString('o')
        verifiedInClient = $true
        costBasis        = 'unknown'
        quota            = 'unknown'
        attempts         = @(foreach ($task in 1..48) {
                foreach ($attempt in 1..3) {
                    @{
                        id        = [guid]::NewGuid().ToString('N')
                        task      = $task
                        taskHash  = $suite.Tasks[$task].Hash
                        latencyMs = 100 * $attempt
                        result    = 'pass'
                    }
                }
            })
    }
}
