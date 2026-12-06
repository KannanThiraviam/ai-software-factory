#requires -Version 7.3
<#
.SYNOPSIS
One scheduled tick of the work pipeline for a single ticket.
.DESCRIPTION
Deterministic, cheap checks (GitHub API) run first. `lastObserved` (advances
every tick) detects change for the stall counter; `lastProcessed` (advances
only once a real gate pass is recorded) gates whether a revision is ever
considered done. Gate results are NEVER taken on the model's word alone:
unless an actual -GateScriptPath (a .ps1 that emits exactly one $true/$false)
is supplied by the caller (wiring in real, repo-specific lint/test/smoke
commands — a builder task, since this script can't know another repo's
commands), GATE_RESULT is forced to NOT_RUN in code regardless of what the
model claims, matching the "orchestrator verifies, never trusts self-report"
principle from the design doc. The gate script's output is required to be
exactly one boolean — PowerShell treats a 2+ item array as truthy regardless
of contents, so a gate script that logs anything before returning $false
would otherwise be silently read as a pass. A pure idle Devin poll (nothing new, no revision pending) does NOT
consume the review-round budget — only ticks with actual pending gate work
do, so a quiet, healthy ticket can't accidentally hit the total-round cap.

The LLM is invoked read-only (propose, never post) with a scrubbed
child-process environment and only the playwright tool. The only thing
allowed to write is github-poster.psm1, called directly from this script,
never by the LLM. GitHub posts carry a hidden intent-id marker so
reconciliation matches reliably (case-sensitively, by id), with full
pagination (not just page 1). Multi-line response fields use a per-call
random nonce in their delimiters, so content that happens to contain the
literal word "END" can't truncate parsing.

A pending send-intent is ALWAYS reconciled first, before any new proposal
work — persisted to disk *before* the corresponding send is attempted. An
inconclusive reconciliation (including a Copilot call that itself throws)
is never grounds to resend; it retries a bounded number of times, then
escalates.

This script does not call the Jira client — Jira intake is a one-time
interactive kickoff step done by Copilot with the human.

Exit codes (same convention as scripts/review-local-plan.ps1):
  0 = nothing needed this tick, or completed cleanly with no escalation
  2 = escalation raised — needs the operator
  1 = error / incomplete tick

GENUINELY UNVERIFIED, NOT JUST UNTESTED — confirm in the pilot:
  - Whether `copilot -p --allow-tool playwright` actually RESTRICTS the
    agent to only that tool. Both read and send phases get the identical
    grant; there is no technical read/write separation, only the prompt.
  - The exact `copilot -p` CLI flags below.
  - Whether a just-set env var reaches the scheduled task's process.
#>
[CmdletBinding()]
param(
    [Parameter(Mandatory)][string]$TicketKey,
    [Parameter(Mandatory)][string]$StateRoot,
    [Parameter(Mandatory)][string]$GitHubOwner,
    [Parameter(Mandatory)][string]$GitHubRepo,
    [Parameter(Mandatory)][string]$GitHubTokenEnvVar,   # NAME of an env var holding a comment-only token — never the token itself
    [int]$PRNumber,
    [string]$DevinSessionUrl,
    [string]$GateScriptPath,             # optional: path to a .ps1 that takes (PullRequest hashtable, HeadSha) and
                                          # writes exactly one $true/$false as its only output. Omit => gate is
                                          # always NOT_RUN. A path (not a scriptblock) because scheduled tasks pass
                                          # string arguments, not in-memory objects — this threads through
                                          # register-work-scheduler.ps1's argument list.
    [ValidateSet('medium', 'high')][string]$Effort = 'medium',
    [int]$CopilotTimeoutSeconds = 180,
    [int]$ReconcileGraceMinutes = 10,
    [int]$MaxInconclusiveReconciles = 2,
    [int]$MaxDiffReviewRoundTrips = 8,
    [int]$MaxConsecutiveNotRun = 3
)
$ErrorActionPreference = 'Stop'
$here = $PSScriptRoot
Import-Module (Join-Path $here 'factory-state.psm1') -Force
Import-Module (Join-Path $here 'github-client.psm1') -Force
Import-Module (Join-Path $here 'github-poster.psm1') -Force

$githubToken = [Environment]::GetEnvironmentVariable($GitHubTokenEnvVar)
if (!$githubToken) { throw "Env var $GitHubTokenEnvVar is not set in this process. Refusing to proceed without a token." }

function Get-TextHash([string]$Text) {
    $sha = [Security.Cryptography.SHA256]::Create()
    try { -join ($sha.ComputeHash([Text.Encoding]::UTF8.GetBytes($Text)) | ForEach-Object { $_.ToString('x2') }) }
    finally { $sha.Dispose() }
}
function Get-MinutesSince([string]$IsoTimestamp) {
    # Force both sides to UTC explicitly before subtracting. Empirically, PowerShell's [datetime]
    # cast on a 'Z'-suffixed ISO string already converts to local Kind correctly on this host, so this
    # wasn't reproduced as an actual bug here — but forcing UTC on both sides is free and removes any
    # doubt about Kind-mismatched subtraction on a different host/culture.
    ((Get-Date).ToUniversalTime() - ([datetime]$IsoTimestamp).ToUniversalTime()).TotalMinutes
}

function Invoke-ScrubbedCopilot {
    param([Parameter(Mandatory)][string]$Prompt, [Parameter(Mandatory)][string[]]$AllowTool, [Parameter(Mandatory)][string]$OutFile, [int]$TimeoutSeconds = 180)
    $psi = [Diagnostics.ProcessStartInfo]::new()
    $psi.FileName = 'copilot'
    foreach ($t in $AllowTool) { $psi.ArgumentList.Add('--allow-tool'); $psi.ArgumentList.Add($t) }
    $psi.ArgumentList.Add('-p'); $psi.ArgumentList.Add('-m'); $psi.ArgumentList.Add('claude-sonnet-5')
    $psi.ArgumentList.Add('--output-last-message'); $psi.ArgumentList.Add($OutFile)
    $psi.ArgumentList.Add('-')
    $psi.RedirectStandardInput = $true
    $psi.RedirectStandardOutput = $true
    $psi.RedirectStandardError = $true
    $psi.UseShellExecute = $false
    $psi.EnvironmentVariables.Remove($GitHubTokenEnvVar)
    foreach ($key in @($psi.EnvironmentVariables.Keys)) {
        if ($psi.EnvironmentVariables[$key] -eq $githubToken) { $psi.EnvironmentVariables.Remove($key) }
    }
    $proc = [Diagnostics.Process]::new()
    $proc.StartInfo = $psi
    $stderr = [Text.StringBuilder]::new()
    $errHandler = { if ($null -ne $EventArgs.Data) { [void]$Event.MessageData.AppendLine($EventArgs.Data) } }
    Register-ObjectEvent -InputObject $proc -EventName OutputDataReceived -Action { } | Out-Null
    Register-ObjectEvent -InputObject $proc -EventName ErrorDataReceived -Action $errHandler -MessageData $stderr | Out-Null
    try {
        [void]$proc.Start()
        $proc.BeginOutputReadLine(); $proc.BeginErrorReadLine()
        $writeTask = $proc.StandardInput.WriteAsync($Prompt)
        if (!$writeTask.Wait($TimeoutSeconds * 1000)) {
            try { $proc.Kill($true) } catch {}
            throw "copilot timed out being handed the prompt after $TimeoutSeconds s and was killed."
        }
        $proc.StandardInput.Close()
        if (!$proc.WaitForExit($TimeoutSeconds * 1000)) {
            try { $proc.Kill($true) } catch {}
            throw "copilot timed out after $TimeoutSeconds s and was killed. stderr so far: $($stderr.ToString())"
        }
        if ($proc.ExitCode -ne 0) { throw "copilot exited $($proc.ExitCode): $($stderr.ToString())" }
    } finally {
        Get-EventSubscriber | Where-Object { $_.SourceObject -eq $proc } | Unregister-Event
        $proc.Dispose()
    }
}

function Invoke-CopilotOrNull {
    <# Wraps Invoke-ScrubbedCopilot so a timeout/crash becomes $null instead of an unhandled exception
       that would skip every counter/escalation path below it. #>
    param([string]$Prompt, [string[]]$AllowTool, [string]$OutFile, [int]$TimeoutSeconds)
    try {
        Invoke-ScrubbedCopilot -Prompt $Prompt -AllowTool $AllowTool -OutFile $OutFile -TimeoutSeconds $TimeoutSeconds
        Get-Content -LiteralPath $OutFile -Raw
    } catch {
        Write-Warning "copilot invocation failed: $($_.Exception.Message)"
        $null
    } finally {
        Remove-Item -LiteralPath $OutFile -Force -ErrorAction SilentlyContinue
    }
}

function Get-Field($text, $name, $nonce) {
    <# Only scans the text BEFORE the first nonce-tagged block — otherwise untrusted content inside
       a block (e.g. Devin's own message, if it happens to contain a line that looks like a field,
       such as "LIVENESS: LIVE") could produce a second match and invalidate an otherwise-complete
       response. Metadata fields always precede the blocks in this prompt's required format. #>
    if (!$text) { return $null }
    $cut = if ($nonce) { $text.IndexOf("_BEGIN_$nonce") } else { -1 }
    $scope = if ($cut -ge 0) { $text.Substring(0, $cut) } else { $text }
    $matches = [regex]::Matches($scope, "^${name}:\s*(\S+)\s*$", 'Multiline')
    if ($matches.Count -eq 1) { $matches[0].Groups[1].Value.Trim() } else { $null }
}
function Get-Block($text, $name, $nonce) {
    if (!$text) { return $null }
    $matches = [regex]::Matches($text, "${name}_BEGIN_${nonce}\s*\r?\n(.*?)\r?\n?${name}_END_${nonce}", 'Singleline')
    if ($matches.Count -eq 1) { $matches[0].Groups[1].Value } else { $null }
}
function New-IntentMarker([string]$IntentId) { "<!-- factory-intent:$IntentId -->" }
function Invoke-GitHubOrNull {
    <# Wraps a GitHub call so a thrown exception (network/API error) becomes $null instead of an
       unhandled crash that would skip every counter/escalation path below it — same pattern as
       Invoke-CopilotOrNull, for the same reason. #>
    param([Parameter(Mandatory)][scriptblock]$Call)
    try { & $Call }
    catch { Write-Warning "GitHub call failed: $($_.Exception.Message)"; $null }
}
function Get-GateResult {
    param([string]$GateScriptPath, [bool]$PendingGateWork, $PullRequest, [string]$HeadSha)
    if (!$GateScriptPath -or !$PendingGateWork) { return 'NOT_RUN' }
    try {
        # @() forces enumeration so a gate script that logs anything before its real result doesn't
        # get silently coerced to "truthy" by PowerShell's array-to-bool conversion (a non-empty
        # array of 2+ items is true regardless of contents) — require EXACTLY one real boolean.
        $output = @(& $GateScriptPath $PullRequest $HeadSha)
        if ($output.Count -ne 1 -or $output[0] -isnot [bool]) {
            Write-Warning "GateScriptPath returned $($output.Count) item(s), not exactly one boolean — treating as FAILED rather than guessing."
            return 'FAILED'
        }
        if ($output[0]) { 'PASSED' } else { 'FAILED' }
    } catch {
        Write-Warning "GateScriptPath threw: $($_.Exception.Message) — treating as FAILED."
        'FAILED'
    }
}

$lockHandle = Enter-TickLock -StateRoot $StateRoot -TicketKey $TicketKey
if (!$lockHandle) { "Tick already in flight for $TicketKey. Skipping."; exit 0 }

try {
    $state = Get-TicketState -StateRoot $StateRoot -TicketKey $TicketKey
    if (!$state) { $state = New-TicketState -TicketKey $TicketKey; Set-TicketState -StateRoot $StateRoot -TicketKey $TicketKey -State $state }
    if ($state.status -ne 'active') { "Ticket $TicketKey is $($state.status) ($($state.pauseReason)). Nothing to do."; exit 0 }
    if (!$state.Contains('reconcileAttempts')) { $state.reconcileAttempts = 0 }

    if ($PRNumber -and !$state.pullRequest) { $state.pullRequest = [ordered]@{ owner = $GitHubOwner; repo = $GitHubRepo; number = $PRNumber } }
    if ($DevinSessionUrl -and !$state.devinSessionUrl) { $state.devinSessionUrl = $DevinSessionUrl }
    $devinLiaisonSkill = Get-Content -LiteralPath (Join-Path $here '..\..\skills\devin-liaison\SKILL.md') -Raw

    # ---- reconcile any pending send BEFORE doing anything else this tick ----
    if ($state.pendingSendIntent) {
        $intent = $state.pendingSendIntent
        $marker = New-IntentMarker $intent.id
        $outcome = 'INCONCLUSIVE'
        if ($intent.channel -eq 'github') {
            if (!$state.pullRequest) {
                Set-TicketStatusInMemory -State $state -Status paused -Reason 'Corrupt state: a pending GitHub send intent exists with no PR bound.' | Out-Null
                Set-TicketState -StateRoot $StateRoot -TicketKey $TicketKey -State $state
                "ESCALATION for ${TicketKey}: unreconcilable send intent (no PR bound)."; exit 2
            }
            $comments = Invoke-GitHubOrNull { Get-PullRequestComments -Owner $state.pullRequest.owner -Repo $state.pullRequest.repo -Number $state.pullRequest.number -Token $githubToken }
            $outcome = if ($null -eq $comments) { 'INCONCLUSIVE' }
                       elseif ($comments | Where-Object { $_.body -cmatch [regex]::Escape($marker) }) { 'FOUND' }
                       else { 'NOT_FOUND' }
        } elseif ($intent.channel -eq 'devin' -and $state.devinSessionUrl) {
            $checkPrompt = @"
$devinLiaisonSkill

Check the Devin session at $($state.devinSessionUrl). Does the conversation already contain this exact message (sent by us)?
---
$($intent.content)
---
First run the liveness check. Report exactly:
LIVENESS: LIVE|NOT_LIVE
RECONCILE: FOUND|NOT_FOUND
"@
            $tmp = [IO.Path]::GetTempFileName()
            $checkResponse = Invoke-CopilotOrNull -Prompt $checkPrompt -AllowTool @('playwright') -OutFile $tmp -TimeoutSeconds $CopilotTimeoutSeconds
            $checkLiveness = Get-Field $checkResponse 'LIVENESS' $null
            $checkReconcile = Get-Field $checkResponse 'RECONCILE' $null
            if ($checkLiveness -eq 'NOT_LIVE') {
                Set-TicketStatusInMemory -State $state -Status paused -Reason 'Devin session not live while reconciling a pending send.' | Out-Null
                Set-TicketState -StateRoot $StateRoot -TicketKey $TicketKey -State $state
                "ESCALATION for ${TicketKey}: Devin not live during send reconciliation."; exit 2
            }
            if ($checkLiveness -eq 'LIVE' -and $checkReconcile -in @('FOUND', 'NOT_FOUND')) { $outcome = $checkReconcile }
            # else: $checkResponse was $null (the copilot call itself failed) or malformed — stays INCONCLUSIVE.
        }

        if ($outcome -eq 'FOUND') {
            Clear-SendIntentInMemory -State $state -IntentId $intent.id | Out-Null
            $state.reconcileAttempts = 0
            Set-TicketState -StateRoot $StateRoot -TicketKey $TicketKey -State $state
            "Reconciled: $TicketKey's pending send was delivered."; exit 0
        } elseif ($outcome -eq 'NOT_FOUND') {
            $intentAgeMinutes = Get-MinutesSince $intent.createdAt
            if ($intentAgeMinutes -lt $ReconcileGraceMinutes) {
                Set-HeartbeatInMemory -State $state | Out-Null
                Set-TicketState -StateRoot $StateRoot -TicketKey $TicketKey -State $state
                "Pending send intent for $TicketKey is only $([int]$intentAgeMinutes) min old. Trying again next tick."; exit 0
            }
            if ($intent.channel -eq 'github') {
                $posted = Invoke-GitHubOrNull { Add-PullRequestComment -Owner $state.pullRequest.owner -Repo $state.pullRequest.repo -Number $state.pullRequest.number -Body "$($intent.content)`n`n$marker" -Token $githubToken; $true }
                if ($posted) {
                    Clear-SendIntentInMemory -State $state -IntentId $intent.id | Out-Null
                    $state.reconcileAttempts = 0
                    Set-TicketState -StateRoot $StateRoot -TicketKey $TicketKey -State $state
                } else {
                    $state.reconcileAttempts++   # the post call itself failed — bounded the same as any other inconclusive outcome
                    if ($state.reconcileAttempts -ge $MaxInconclusiveReconciles) {
                        Set-TicketStatusInMemory -State $state -Status paused -Reason "GitHub comment post failed $($state.reconcileAttempts) times while resending a confirmed-undelivered intent." | Out-Null
                        Set-TicketState -StateRoot $StateRoot -TicketKey $TicketKey -State $state
                        "ESCALATION for ${TicketKey}: repeated GitHub post failure during resend."; exit 2
                    }
                    Set-HeartbeatInMemory -State $state -Failure 'GitHub post failed during resend.' | Out-Null
                    Set-TicketState -StateRoot $StateRoot -TicketKey $TicketKey -State $state
                    "GitHub post failed for $TicketKey (attempt $($state.reconcileAttempts)). Retrying next tick."; exit 1
                }
            } else {
                $resendPrompt = @"
$devinLiaisonSkill

Send this EXACT text into the Devin session at $($state.devinSessionUrl) — confirmed not yet delivered after $([int]$intentAgeMinutes) minutes, so this is a resend. Do not alter it. Re-run the liveness check first.
---
$($intent.content)
---
Report exactly one line, exactly one of: SENT or SEND_UNCONFIRMED or UNKNOWN.
"@
                $tmp2 = [IO.Path]::GetTempFileName()
                $resendResponse = Invoke-CopilotOrNull -Prompt $resendPrompt -AllowTool @('playwright') -OutFile $tmp2 -TimeoutSeconds $CopilotTimeoutSeconds
                $resendResult = if ($resendResponse) { $resendResponse.Trim() } else { 'CALL_FAILED' }
                if ($resendResult -eq 'SENT') {
                    $state.reconcileAttempts = 0
                    Clear-SendIntentInMemory -State $state -IntentId $intent.id | Out-Null
                    Set-TicketState -StateRoot $StateRoot -TicketKey $TicketKey -State $state
                } else {
                    # A failed resend MUST count toward the bound too — otherwise an intent that keeps
                    # failing to resend would retry forever, every tick, with no escalation ever firing.
                    $state.reconcileAttempts++
                    if ($state.reconcileAttempts -ge $MaxInconclusiveReconciles) {
                        Set-TicketStatusInMemory -State $state -Status paused -Reason "Resend to Devin failed/unconfirmed $($state.reconcileAttempts) times ($resendResult) — needs a human to look directly." | Out-Null
                        Set-TicketState -StateRoot $StateRoot -TicketKey $TicketKey -State $state
                        "ESCALATION for ${TicketKey}: repeated resend failure."; exit 2
                    }
                    Set-HeartbeatInMemory -State $state -Failure "Resend still unconfirmed: $resendResult" | Out-Null
                    Set-TicketState -StateRoot $StateRoot -TicketKey $TicketKey -State $state
                    "Resend unconfirmed for $TicketKey ($resendResult, attempt $($state.reconcileAttempts)). Retrying next tick."; exit 1
                }
            }
            "Reconciled (not found) and resent pending intent for $TicketKey."; exit 0
        } else {
            # INCONCLUSIVE — including when the copilot call itself threw. Never resend on this; bound the retries.
            $state.reconcileAttempts++
            if ($state.reconcileAttempts -ge $MaxInconclusiveReconciles) {
                Set-TicketStatusInMemory -State $state -Status paused -Reason "Could not confirm delivery of a pending send after $($state.reconcileAttempts) inconclusive checks (including possible copilot call failures) — needs a human to look directly." | Out-Null
                Set-TicketState -StateRoot $StateRoot -TicketKey $TicketKey -State $state
                "ESCALATION for ${TicketKey}: send delivery inconclusive after repeated checks."; exit 2
            }
            Set-HeartbeatInMemory -State $state -Failure 'Send reconciliation inconclusive; retrying the check next tick.' | Out-Null
            Set-TicketState -StateRoot $StateRoot -TicketKey $TicketKey -State $state
            "Inconclusive reconciliation for $TicketKey (attempt $($state.reconcileAttempts)). Retrying next tick."; exit 0
        }
    }

    $prBound = [bool]$state.pullRequest

    # ---- deterministic, cheap: GitHub-side check (no LLM, no browser) ----
    $hb = $null
    $revisionChangedSinceLastObserved = $false
    if ($prBound) {
        $hb = Invoke-GitHubOrNull { Get-PullRequestHeadBase -Owner $state.pullRequest.owner -Repo $state.pullRequest.repo -Number $state.pullRequest.number -Token $githubToken }
        if (!$hb) {
            Set-HeartbeatInMemory -State $state -Failure 'GitHub head/base check failed this tick.' | Out-Null
            Set-TicketState -StateRoot $StateRoot -TicketKey $TicketKey -State $state
            "GitHub check failed for $TicketKey this tick. Retrying next tick."; exit 1
        }
        $revisionChangedSinceLastObserved = ($hb.HeadSha -ne $state.lastObserved.headSha) -or ($hb.BaseSha -ne $state.lastObserved.baseSha)
    }
    $pendingGateWork = $prBound -and (($hb.HeadSha -ne $state.lastProcessed.headSha) -or ($hb.BaseSha -ne $state.lastProcessed.baseSha))

    if ($revisionChangedSinceLastObserved) {
        $state.rounds.transientRetries = 0
        $state.lastObserved.headSha = $hb.HeadSha
        $state.lastObserved.baseSha = $hb.BaseSha
    }

    $needsDevinCheck = [bool]$state.devinSessionUrl
    if (!$pendingGateWork -and !$needsDevinCheck) {
        Set-HeartbeatInMemory -State $state -Success | Out-Null
        Set-TicketState -StateRoot $StateRoot -TicketKey $TicketKey -State $state
        "Nothing new for $TicketKey this tick."; exit 0
    }
    $ghStatus = if ($pendingGateWork) { Invoke-GitHubOrNull { Get-CombinedStatus -Owner $state.pullRequest.owner -Repo $state.pullRequest.repo -Sha $hb.HeadSha -Token $githubToken } } else { $null }

    # Gated on $pendingGateWork, matching the increment below — an idle Devin-only poll must never
    # trip this, even if the ticket legitimately used up its round budget on real gate work earlier.
    if ($pendingGateWork -and $state.rounds.diffReviewRoundTrips -ge $MaxDiffReviewRoundTrips) {
        Set-TicketStatusInMemory -State $state -Status paused -Reason "Hit the total review-round cap ($MaxDiffReviewRoundTrips)." | Out-Null
        Set-TicketState -StateRoot $StateRoot -TicketKey $TicketKey -State $state
        "ESCALATION for ${TicketKey}: total round cap reached."; exit 2
    }

    # ---- LLM phase 1: READ ONLY, playwright only, scrubbed environment ----
    $nonce = [guid]::NewGuid().ToString('N').Substring(0, 8)
    $gatePrompt = @"
You are reviewing work for ticket $TicketKey. Read-only this round — propose, do not send or post anything. You have no credential and no shell/git/gh tool access; only Playwright, scoped to the Devin session below.

Ticket plan revision: $($state.planRevision)
Last gate-passed revision: head=$($state.lastProcessed.headSha) base=$($state.lastProcessed.baseSha)
Last gate result: $($state.lastGateResult)
Last round's open disagreement (compare against this, not vague memory): $(if ($state.lastDisagreement) { $state.lastDisagreement } else { 'none recorded' })
Pending gate/review work on a revision not yet passed: $pendingGateWork $(if ($hb) { "(head=$($hb.HeadSha) base=$($hb.BaseSha))" })
$(if ($ghStatus) { "Combined status at that head: $($ghStatus.state)" })
Devin session: $(if ($state.devinSessionUrl) { $state.devinSessionUrl } else { 'none yet' })
Last Devin message we already processed (hash): $($state.lastObserved.devinMessageHash)

$devinLiaisonSkill

Tasks this round:
1. If a Devin session URL is given above (not "none yet"), run the liveness check and read the latest message — report LIVE or NOT_LIVE, never NONE, when a session is given. Report the exact message text even if you believe it's unchanged — we compare the hash on our side.
2. You do NOT have tool access to run the project's gate — report GATE_RESULT as NOT_RUN unless real gate output is supplied to you (it isn't, in this version).
3. Propose (do not send) any answer to Devin or any review comment. If nothing actually needs saying, propose NONE.
4. Compare any open disagreement against "last round's open disagreement": SAME (reworded counts), NEW, or NONE. Is there a requirement/scope question needing a human decision?

The delimiters below include a one-time tag ($nonce) — use it exactly as shown, don't invent your own. End with exactly this block and nothing after it:
LIVENESS: LIVE|NOT_LIVE|NONE
GATE_RESULT: PASSED|FAILED|NOT_RUN
PROPOSAL_CHANNEL: devin|github|NONE
VERDICT: NO_DISAGREEMENT|NEW_DISAGREEMENT|SAME_DISAGREEMENT|NEEDS_HUMAN_SCOPE_DECISION
DEVIN_MESSAGE_BEGIN_$nonce
<exact latest message text, or NONE if no session>
DEVIN_MESSAGE_END_$nonce
DISAGREEMENT_SUMMARY_BEGIN_$nonce
<short text, or NONE>
DISAGREEMENT_SUMMARY_END_$nonce
PROPOSAL_BEGIN_$nonce
<exact proposed text, or NONE — may be multiple lines>
PROPOSAL_END_$nonce
"@

    $tmp = [IO.Path]::GetTempFileName()
    $response = Invoke-CopilotOrNull -Prompt $gatePrompt -AllowTool @('playwright') -OutFile $tmp -TimeoutSeconds $CopilotTimeoutSeconds

    $liveness   = Get-Field $response 'LIVENESS' $nonce
    $gateClaim  = Get-Field $response 'GATE_RESULT' $nonce
    $channel    = Get-Field $response 'PROPOSAL_CHANNEL' $nonce
    $verdict    = Get-Field $response 'VERDICT' $nonce
    $devinMessage = Get-Block $response 'DEVIN_MESSAGE' $nonce
    $disagreementSummary = Get-Block $response 'DISAGREEMENT_SUMMARY' $nonce
    $proposal   = Get-Block $response 'PROPOSAL' $nonce

    $incomplete = (!$response) -or
                  ($verdict -notin @('NO_DISAGREEMENT', 'NEW_DISAGREEMENT', 'SAME_DISAGREEMENT', 'NEEDS_HUMAN_SCOPE_DECISION')) -or
                  ($liveness -notin @('LIVE', 'NOT_LIVE', 'NONE')) -or ($gateClaim -notin @('PASSED', 'FAILED', 'NOT_RUN')) -or
                  ($channel -notin @('devin', 'github', 'NONE')) -or
                  ($state.devinSessionUrl -and $liveness -eq 'NONE') -or
                  ($channel -eq 'devin' -and !$state.devinSessionUrl) -or ($channel -eq 'github' -and !$prBound) -or
                  (!$proposal) -or (!$disagreementSummary) -or (!$devinMessage) -or
                  ($channel -eq 'NONE' -and $proposal -ne 'NONE') -or ($channel -ne 'NONE' -and $proposal -eq 'NONE')
    if ($incomplete) {
        # Bounded the same way as any other repeated failure — otherwise a Copilot CLI that keeps
        # erroring, or keeps producing malformed output, would retry forever every 5 minutes with no
        # counter ever moving and no escalation ever firing.
        if (!$state.Contains('mainCallFailures')) { $state.mainCallFailures = 0 }
        $state.mainCallFailures++
        if ($state.mainCallFailures -ge $MaxInconclusiveReconciles) {
            Set-TicketStatusInMemory -State $state -Status paused -Reason "The main review call failed or returned an unparseable/inconsistent response $($state.mainCallFailures) times in a row." | Out-Null
            Set-TicketState -StateRoot $StateRoot -TicketKey $TicketKey -State $state
            "ESCALATION for ${TicketKey}: repeated main-call failure."; exit 2
        }
        Set-HeartbeatInMemory -State $state -Failure "Unparseable/inconsistent response or failed copilot call (liveness=$liveness verdict=$verdict channel=$channel)" | Out-Null
        Set-TicketState -StateRoot $StateRoot -TicketKey $TicketKey -State $state
        Write-Error "Tick for ${TicketKey}: incomplete/inconsistent model response or call failure (attempt $($state.mainCallFailures)). Not acting on it."
        exit 1
    }
    if ($state.Contains('mainCallFailures') -and $state.mainCallFailures -gt 0) { $state.mainCallFailures = 0 }

    if ($liveness -eq 'NOT_LIVE') {
        Set-TicketStatusInMemory -State $state -Status paused -Reason 'Devin session not live (SSO/auth failure) — needs a human to re-authenticate.' | Out-Null
        Set-TicketState -StateRoot $StateRoot -TicketKey $TicketKey -State $state
        "ESCALATION for ${TicketKey}: Devin session liveness check failed."; exit 2
    }
    if ($verdict -eq 'NEEDS_HUMAN_SCOPE_DECISION') {
        Set-TicketStatusInMemory -State $state -Status paused -Reason 'Unclear requirement or proposed scope change — needs a human decision, not another round.' | Out-Null
        Set-TicketState -StateRoot $StateRoot -TicketKey $TicketKey -State $state
        "ESCALATION for ${TicketKey}: scope/requirement decision needed."; exit 2
    }

    # Idle polls (no pending gate work) don't consume the review-round budget — only ticks with
    # actual revision work to review do, so a quiet, healthy ticket can't hit the total-round cap.
    if ($pendingGateWork) { $state.rounds.diffReviewRoundTrips++ }
    if ($verdict -eq 'SAME_DISAGREEMENT') { $state.rounds.disagreementStreak++ }
    elseif ($verdict -eq 'NEW_DISAGREEMENT') { $state.rounds.disagreementStreak = 1 }
    elseif ($verdict -eq 'NO_DISAGREEMENT') { $state.rounds.disagreementStreak = 0 }
    $state.lastDisagreement = if ($disagreementSummary -ne 'NONE') { $disagreementSummary.Trim() } else { $null }

    # The gate result used for logic is CODE-determined, never the model's claim, unless a real
    # -GateScriptPath was supplied. The model's claim is kept only for visibility/debugging.
    $state.modelClaimedGateResult = $gateClaim
    $gateResult = Get-GateResult -GateScriptPath $GateScriptPath -PendingGateWork $pendingGateWork -PullRequest $state.pullRequest -HeadSha $hb.HeadSha
    $state.lastGateResult = $gateResult
    if ($gateResult -eq 'NOT_RUN' -and $pendingGateWork) { $state.rounds.transientRetries++ } else { $state.rounds.transientRetries = 0 }

    if ($verdict -eq 'SAME_DISAGREEMENT' -and $state.rounds.disagreementStreak -ge 2) {
        Set-TicketStatusInMemory -State $state -Status paused -Reason 'Same disagreement survived two round-trips — escalating instead of a third attempt.' | Out-Null
        Set-TicketState -StateRoot $StateRoot -TicketKey $TicketKey -State $state
        "ESCALATION for ${TicketKey}: deadlock after 2 round-trips."; exit 2
    }
    if ($state.rounds.transientRetries -ge $MaxConsecutiveNotRun) {
        Set-TicketStatusInMemory -State $state -Status paused -Reason 'The gate has never actually run on this revision after repeated ticks — no -GateScriptPath is wired in for this repo yet.' | Out-Null
        Set-TicketState -StateRoot $StateRoot -TicketKey $TicketKey -State $state
        "ESCALATION for ${TicketKey}: gate never ran after $MaxConsecutiveNotRun ticks."; exit 2
    }

    # Redundant-answer guard, enforced in code: if the Devin message hash hasn't changed and there's
    # no pending gate work either, don't act on a proposal even if the model made one anyway.
    $devinMessageUnchanged = ($devinMessage -ne 'NONE') -and ($state.lastObserved.devinMessageHash) -and ((Get-TextHash $devinMessage) -eq $state.lastObserved.devinMessageHash)
    if ($devinMessageUnchanged -and !$pendingGateWork -and $channel -eq 'devin' -and $proposal -ne 'NONE') {
        Write-Warning "Suppressing a proposal for an unchanged Devin message (model proposed one anyway)."
        $proposal = 'NONE'; $channel = 'NONE'
    }
    if ($devinMessage -ne 'NONE') { $state.lastObserved.devinMessageHash = Get-TextHash $devinMessage }

    # ---- send phase: persist the intent (with its marker, for GitHub) to disk BEFORE attempting the send ----
    if ($proposal -ne 'NONE' -and $verdict -ne 'SAME_DISAGREEMENT') {
        $intentId = Add-SendIntentInMemory -State $state -Channel $channel -Content $proposal
        Set-TicketState -StateRoot $StateRoot -TicketKey $TicketKey -State $state

        if ($channel -eq 'github') {
            $marker = New-IntentMarker $intentId
            # The intent is already durably persisted above (before this call). If this throws, the
            # next tick's reconciliation path picks it up and resends after the grace period — already
            # bounded there — so this just needs to not crash the current tick uncaught.
            $posted = Invoke-GitHubOrNull { Add-PullRequestComment -Owner $state.pullRequest.owner -Repo $state.pullRequest.repo -Number $state.pullRequest.number -Body "$proposal`n`n$marker" -Token $githubToken; $true }
            if ($posted) {
                Clear-SendIntentInMemory -State $state -IntentId $intentId | Out-Null
            } else {
                Set-HeartbeatInMemory -State $state -Failure 'GitHub post failed; pending intent left for next-tick reconciliation.' | Out-Null
                Set-TicketState -StateRoot $StateRoot -TicketKey $TicketKey -State $state
                "GitHub post failed for $TicketKey. Will reconcile next tick."; exit 1
            }
        } else {
            $sendPrompt = @"
$devinLiaisonSkill

Send this EXACT approved text into the Devin session at $($state.devinSessionUrl). Do not alter it. Re-run the liveness check first.
---
$proposal
---
Report exactly one line, exactly one of: SENT or SEND_UNCONFIRMED or UNKNOWN.
"@
            $sendTmp = [IO.Path]::GetTempFileName()
            $sendResponse = Invoke-CopilotOrNull -Prompt $sendPrompt -AllowTool @('playwright') -OutFile $sendTmp -TimeoutSeconds $CopilotTimeoutSeconds
            $sendResult = if ($sendResponse) { $sendResponse.Trim() } else { 'CALL_FAILED' }
            if ($sendResult -eq 'SENT') {
                Clear-SendIntentInMemory -State $state -IntentId $intentId | Out-Null
            } else {
                Set-HeartbeatInMemory -State $state -Failure "Send unconfirmed: $sendResult" | Out-Null
                Set-TicketState -StateRoot $StateRoot -TicketKey $TicketKey -State $state
                "Send unconfirmed for $TicketKey ($sendResult). Will reconcile next tick."; exit 1
            }
        }
    }

    if ($pendingGateWork -and $gateResult -eq 'PASSED') {
        $recheck = Invoke-GitHubOrNull { Get-PullRequestHeadBase -Owner $state.pullRequest.owner -Repo $state.pullRequest.repo -Number $state.pullRequest.number -Token $githubToken }
        # A failed recheck means we DON'T know it's still current — the safe default is to not advance
        # lastProcessed rather than assume it's fine; the next tick will just re-review it.
        if ($recheck -and $recheck.HeadSha -eq $hb.HeadSha -and $recheck.BaseSha -eq $hb.BaseSha) {
            $state.lastProcessed.headSha = $hb.HeadSha
            $state.lastProcessed.baseSha = $hb.BaseSha
        }
    }

    Set-HeartbeatInMemory -State $state -Success | Out-Null
    Set-TicketState -StateRoot $StateRoot -TicketKey $TicketKey -State $state
    "Tick complete for $TicketKey. verdict=$verdict gate=$gateResult"
    exit 0
} finally {
    Exit-TickLock -StateRoot $StateRoot -TicketKey $TicketKey -LockHandle $lockHandle
}
