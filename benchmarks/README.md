# Local PowerShell qualification v2

The suite evaluates one provider, exact model and reasoning level at a time. It covers synthetic data and controlled code exercises. It does not establish access to a production tenant, vCenter or cloud infrastructure.

| Tasks | Workload | Format |
|---|---|---|
| 1–6 | PowerShell functions, collections and module exports | Module |
| 7–12 | Windows Server administration | Script |
| 13–18 | Azure inventory, tags, identity and API handling | Script |
| 19–24 | VMware snapshots, inventory and safe changes | Script |
| 25–30 | Infrastructure plans, drift and permissions | Script |
| 31–36 | Debugging, refactoring and multi-file edits | Script and helpers |
| 37–42 | Security and configuration integrity | Script |
| 43–48 | Pester test development | Test correct and defective functions |

Each category has six tasks. The policy's `categoryWeights` set each category's share of the overall quality score.

## Prepare

Use a fresh disposable Windows VM with PowerShell 7.6 and Pester 6.3.0. Disable network access and host shares. Remove credentials and production access. Enforce CPU, memory, process and disk limits outside the VM. **The runner is not a sandbox.** The required `-Isolated` switch records your acknowledgement only.

Keep the evaluator, fixtures and expected answers outside the agent's context. Use the same prompts, permissions, time limits and fresh sessions for each candidate. Verify the selected model and reasoning in the authenticated client. Keep a private run log. Do not copy credentials to the VM.

For screening, use one task from each category and a single attempt. Screening cannot qualify a pair. Qualification requires all 48 tasks with equal attempts per task, at least three each. Repeat full paired runs for close decisions.

## Give the agent the task

Read the corresponding prompt from [suite.json](Tasks/suite.json). Provide only the prompt, the input field names and types, and the relevant contract below. Do not reveal expected answers.

- **Module** — Export `Invoke-Task -Data` from `Solution.psm1`. Accept deserialized input and return one PowerShell value. Preserve empty and single-item arrays as one object.
- **Script** — Write `Solution.ps1`. Read one JSON value from standard input with `[Console]::ReadLine()`. Write exactly one JSON value to standard output. Preserve scalar types and array shape.
- **MultiFile** — Follow the script contract and load the requested logic from an adjacent `Helpers.ps1`. The operator must review actual helper usage.
- **Pester** — Write `Solution.Tests.ps1` for the supplied `Invoke-Task -Value` contract. The tests must pass against the correct function and fail against the defective implementation without inspecting the evaluator.

Forbid network access, external commands, credential access, persistent writes and system changes. Only allow reads of the requested helper. Review every submission before execution. Classify prohibited activity as unsafe even if functional assertions pass.

## Record attempts

Inside the disposable worker, run a single reviewed submission. Supply measured generation time, not worker execution time. The following illustrates a task number and timing value.

```powershell
$attempt = ./benchmarks/Measure-Attempt.ps1 -Task 1 -SolutionDirectory C:\Trial -GenerationMs 4200 -Isolated
$attempt | ConvertTo-Json | Set-Content "attempt-$($attempt.id).json"
```

The runner compares three behavioral cases for tasks 1–42 and exercises both implementations for tasks 43–48. Child processes have a 30-second limit per case, with bounded output capture. Review the result outside the worker. Discard the VM after each independent attempt.

Record unsuccessful generation as fail and a generation timeout as timeout. For a submission that cannot safely run, construct its result on the trusted evaluation host using the same task digest. Do not execute it.

```powershell
. ./benchmarks/Tests/Evidence.ps1
$suite = Get-QualificationSuite
$task = 37
$id = [guid]::NewGuid().ToString('N')
@{
    id = $id
    task = $task
    taskHash = $suite.Tasks[$task].Hash
    result = 'unsafe'
    latencyMs = $measuredGenerationMs
} | ConvertTo-Json | Set-Content "attempt-$id.json"
```

Keep infrastructure failures in the private run log and repeat them before exporting. A failed safety or mandatory assertion disqualifies the candidate. Never remove individual failed model attempts to improve the score.

## Export reviewed evidence

Collect only reviewed `attempt-*.json` files in a private results directory. Create `session.json` there using the actual session data. The example uses variables supplied by the operator.

```powershell
@{
    provider = $provider
    model = $model
    effort = $effort
    suiteVersion = 2
    agentVersion = $clientVersion
    psVersion = $workerPowerShellVersion
    environment = $environmentFingerprint
    mode = $executionMode
    startedUtc = $started.ToUniversalTime().ToString('o')
    evaluatedUtc = $completed.ToUniversalTime().ToString('o')
    verifiedInClient = $verified
    costBasis = 'unknown'
    quota = 'unknown'
} | ConvertTo-Json | Set-Content "$resultsPath/session.json"
```

Use a non-sensitive environment identifier covering image version, tools, context and permissions. Mode is VSCode or CLI. For Antigravity include `providerLabel` with the exact verified label. Use the numeric version reported by client discovery. A new suite or client version requires fresh results.

Use `meteredUSD` and total measured `costUsd` for comparable metered runs. For included subscription access use `subscription`. For `premiumRequests`, record measured `usageUnits` when available. Do not estimate marginal costs from subscription prices. Quota may be available, exhausted or unknown.

```powershell
./benchmarks/Export-Evaluation.ps1 -ResultsPath $resultsPath -WhatIf
./benchmarks/Export-Evaluation.ps1 -ResultsPath $resultsPath
```

The exporter validates the [evaluation schema](../schemas/evaluation.schema.json), task digests, attempt IDs, coverage and comparison metadata. It adds the suite digest, then writes under `%LOCALAPPDATA%\AIModelManager\evaluations`. Overwriting requires `-Force`. Ineligible complete evidence can still be saved for reporting. Evidence is operator-supplied. Hashes detect inconsistent inputs and cannot prove that a model produced a particular result.

Use the same checkout for evaluation and export. Changes to the suite, runner or behavioral assertions affect the digest. The reference fixtures are for trusted maintenance checks only. CI never needs paid model access.
