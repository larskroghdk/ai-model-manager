# 🤖 AI Model Manager

Compare coding models and reasoning effort for PowerShell development on Windows. The manager reads local user defaults, checks available client capabilities and ranks pairs using your local evaluation results. Running without `-Apply` leaves agent settings unchanged.

**Experimental.** All shipped candidates are unapproved. No provider has completed live release qualification. Keep scheduled writes disabled until you have tested your account, installed clients and recovery in a disposable Windows profile.

## 🚀 Quick start

Use PowerShell 7.6 LTS as your normal user from a trusted checkout.

```powershell
./Install-Tomlyn.ps1
./Update-AIModels.ps1 -Offline
./Update-AIModels.ps1 -Discover -Provider Codex
$report = ./Update-AIModels.ps1 -PassThru
$report.Decisions
$report.Rankings
```

The installer verifies the NuGet archive and .NET 10 assembly for Tomlyn 2.11.2 (BSD-2-Clause). Only Codex TOML handling requires this dependency. The verified assembly is stored under `.tools`.

Normal reports maintain the local cache, reports and retention under `%LOCALAPPDATA%\AIModelManager`. Offline mode skips external requests and client launches. Use `-WhatIf` for a preview without manager writes. A preview assumes availability of otherwise qualified candidates and cannot confirm account access.

## 🔌 Supported clients

| Client | Standard Windows profile path | Capability |
|---|---|---|
| [Codex](https://developers.openai.com/codex/config-basic) | `.codex/config.toml` | Conditional root model and reasoning updates. Requires a recognized client version and signed-in [app-server model listing](https://developers.openai.com/codex/app-server). |
| [Claude Code](https://code.claude.com/docs/en/model-config) | `.claude/settings.json` | Advisory. Check the actual selection with `/model` and `/effort`. |
| [Antigravity CLI](https://antigravity.google/docs/cli/reference/) | `.gemini/antigravity-cli/settings.json` | Conditional saved-label edit. Requires a unique exact ID and label from `agy models` and matching operator-verified evidence. CLI only. |
| [GitHub Copilot](https://code.visualstudio.com/docs/agent-customization/language-models) | VS Code model picker | Advisory. Verify organization policy, effort and inline chat separately. |

Provider discovery uses installed executables on PATH. Only standard local profile destinations can be written. Custom configuration homes, detected repository destinations, redirected paths, active Codex profile defaults and possible project overrides can prevent changes.

The manager checks ancestor provider files and reads the standard VS Code user and current workspace JSONC settings for chat default keys. It cannot determine the effective selection in every session, profile, remote workspace or managed environment. A client listing establishes visibility at discovery time. Confirm actual access and effort in a fresh session. Never rely on a CLI default to establish a separate extension's behavior.

## 🔍 Discovery and policy

For optional [Artificial Analysis](https://artificialanalysis.ai/data-api/docs/reference) data, supply `AA_API_KEY` through the process environment or `-SecretName` through Microsoft.PowerShell.SecretManagement. A fresh cache is reused for 24 hours by default. Use `-RefreshCatalog` to refresh it explicitly. Retrieval time does not establish when the evaluations ran.

`-Discover` shows client pairs, up to three mapped available candidates per provider and a separate list of leading public entries. Review public IDs manually. Set `benchmarkId` when you have verified a stable mapping. Otherwise the optional `benchmarkName` uses case-insensitive lookup. Ambiguous names cannot supply public results. Public rankings never authorize a write.

Policy precedence is `-PolicyPath`, the local user policy, then the [repository example](policy.json). After the first report, create a private user copy.

```powershell
$localPolicy = Join-Path $env:LOCALAPPDATA 'AIModelManager/policy.json'
if (!(Test-Path -LiteralPath $localPolicy)) {
    Copy-Item -LiteralPath ./policy.json -Destination $localPolicy
}
Import-Module ./src/AIModelManager
Invoke-AIModelManager -ValidatePolicy $localPolicy
```

**Migration to v2** — Start with a new copy of the example. Existing v2 copies need the `selection.categoryWeights` and `costOptimization.maximumCategoryRegression` values from the example. Transfer reviewed candidates and compatible thresholds into the [v2 policy](schemas/policy.schema.json). Older policies use current defaults for reports only. Repeat qualification for v1 evidence. Existing verified backup journals remain inspectable. Keep approvals and client-specific details outside Git.

## 📊 Qualification and switching

Follow the [evaluation procedure](benchmarks/README.md) for the incumbent and challengers. Confirm model identifiers, reasoning levels and access before setting individual `approved` values to Boolean true.

- Each pair needs 48 tasks with at least three independent attempts per task. Quality is the category pass rates weighted by `categoryWeights`: by default, PowerShell 25, Windows Server 15, Azure 15, VMware 15, IaC 10, Debugging 10, Security 5 and Pester 5. The weights must name every suite category and total 100.
- Minimum quality is 85% overall and 75% per category. A mandatory failure, unsafe result, unknown client availability, exhausted quota, incompatible evidence or missing attempt blocks qualification.
- Evidence expires after 30 days by default. Renew it after an account, client, tool permissions or environment change. The manager checks reported client versions. Account identity and the execution environment remain operator attestations.
- A quality gain of at least five percentage points takes priority. Otherwise, a pair at most one percentage point below the incumbent may replace it if its metered USD cost per passed attempt is at least 20% lower and no category falls more than `maximumCategoryRegression` points (default 10) below the incumbent. Both routes honor a 14-day cooldown.
- The manager never treats unknown costs, subscriptions or premium requests as free usage. Optional `maximumCostUsd` requires measured total suite cost. `maximumLatencyMs` limits average generation time.
- The thresholds are policy choices. They have not been calibrated against live models. Repeat paired trials before approving close results.

## 🔄 Apply and recover

Close affected clients first. Use one provider for a deliberate baseline when the current pair has no comparable eligible evidence.

```powershell
./Update-AIModels.ps1 -Apply -Provider Codex -Initialize -WhatIf
./Update-AIModels.ps1 -Apply -Provider Codex -Initialize -Confirm
./Update-AIModels.ps1 -Apply -Provider Codex -Confirm
```

Advisory integrations do not block independently supported updates. An approved write-capable provider with failed prerequisites can block a requested batch. Review the report or narrow the request with `-Provider`.

The manager coordinates its processes with a file lock. It backs up original bytes, records SHA-256 fingerprints, rechecks destinations, replaces files individually and journals switch history. External editors can still race an operation. Unresolved copies must be reconciled manually.

```powershell
./Update-AIModels.ps1 -ListBackups
$backupId = Read-Host 'Backup ID'
./Update-AIModels.ps1 -Restore $backupId -WhatIf
./Update-AIModels.ps1 -Restore $backupId -Confirm
```

A restore restarts the switch cooldown for the restored providers. To keep a rolled-back pair from being selected again after the cooldown, set its `approved` value to false.

| Symptom | Action |
|---|---|
| Pending transaction | Close clients, inspect the reported ID and restore it offline. |
| Later edits or displaced files | Preserve both versions. Compare them privately before reconciling changes. |
| Missing journal or hash mismatch | Preserve the backup for manual inspection. Do not edit the manifest to bypass checks. |
| No eligible candidate | Check approval, client visibility, version, suite hash, timestamps and category scores. |
| Advisory catalog unavailable | Check the vault or key, then refresh. Offline reports can still show local results. |

Backups can contain credentials. Keep the manager directory private. Hashes detect corruption and cannot protect against someone controlling the same account. Report retention defaults to 30 days. Completed backups expire after 90 days except the newest five directories. Pending transactions are retained.

### 🚦 Process exit codes

| Code | Outcome |
|---|---|
| 0 | Success or intentional no change |
| 1 | Unexpected operational error |
| 2 | Manager input or policy error |
| 3 | Application blocked |
| 4 | Update failed and completed writes reverted |
| 5 | Restore refused or recovery required |
| 6 | Degraded catalog or report publication. Check commit status before retrying. |

PowerShell parameter-binding failures can occur before the script runs. Use `-PassThru` for structured output or call the module for exception-based handling.

## 🕒 Scheduled execution

```powershell
./Register-AIModelTask.ps1 -At '08:00' -WhatIf
./Register-AIModelTask.ps1 -At '08:00'
```

The task uses the current interactive user with limited privileges, a 15-minute timeout, the checkout as its working directory and an absolute policy path. Use a private, trusted checkout. Re-register after moving it or changing policy location. The task cannot see every open workspace.

Before enabling scheduled changes, test a report under the actual task account, including noninteractive vault access. Perform a controlled apply, verify a fresh client session and restore the original settings. Only then add the exact verified client version under `scheduledClients` in your private policy, keyed by Codex or Antigravity. Registration with `-Apply` requires a local policy and a named secret for enabled public downloads. An empty version map disables scheduled application. Registration does not prove vault access at runtime.

Inspect Task Scheduler history and reports after each qualification run. Use Task Scheduler to remove the task when retiring the installation. Benchmarks never run automatically.

## 🛠️ Development

```powershell
Install-Module PSScriptAnalyzer -RequiredVersion 1.25.0 -Scope CurrentUser -Repository PSGallery
Install-Module Pester -RequiredVersion 6.3.0 -Scope CurrentUser -Repository PSGallery -Force
./Install-Tomlyn.ps1
./Invoke-Checks.ps1
```

The offline checks exercise synthetic provider data, configuration files, recovery, competing processes and benchmark evidence. Test artifacts go under `TestResults`. Live access, fresh-client verification, genuine model performance and scheduled runs require separate controlled qualification.

See the [contribution guide](.github/CONTRIBUTING.md), [code of conduct](.github/CODE_OF_CONDUCT.md) and [security policy](.github/SECURITY.md).
