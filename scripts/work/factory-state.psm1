#requires -Version 7.3
<#
.SYNOPSIS
State persistence and per-ticket tick locking for the work pipeline.
.DESCRIPTION
One JSON file per ticket under -StateRoot. Disk I/O lives ONLY in
Get-TicketState / Set-TicketState / New-TicketState — every other function
is a pure in-memory mutator on a $State object the caller passes in and
must itself persist with exactly one Set-TicketState call per tick. This
is deliberate: a caller that calls several of these and lets each one do
its own read-modify-write round trip will silently lose whichever write
lost the race — that was a real bug in the first version of this file.

Set-TicketState replaces the destination with [IO.File]::Replace, which is
atomic on NTFS (unlike Move-Item -Force, which can decompose into
delete-then-move on some providers). Enter-TickLock returns the OPEN file
handle, which the caller must keep open (store it, don't discard it) for
the whole tick and pass to Exit-TickLock — the open handle with
FileShare::None IS the lock; a marker file alone, checked and then closed,
is not.
#>

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$script:ReservedWindowsNames = @('CON', 'PRN', 'AUX', 'NUL') + (1..9 | ForEach-Object { "COM$_"; "LPT$_" })

function Test-SafeTicketKey {
    param([Parameter(Mandatory)][string]$TicketKey)
    if ($TicketKey -notmatch '^[A-Za-z0-9][A-Za-z0-9._-]{0,63}$') {
        throw "Ticket key '$TicketKey' isn't safe to use as a filename. Expected something like JIRA-123."
    }
    $bareName = $TicketKey.Split('.')[0]
    if ($bareName.ToUpperInvariant() -in $script:ReservedWindowsNames) {
        throw "Ticket key '$TicketKey' collides with a reserved Windows device name ($bareName). Pick a different key."
    }
}

function Get-StatePath {
    param([Parameter(Mandatory)][string]$StateRoot, [Parameter(Mandatory)][string]$TicketKey)
    Test-SafeTicketKey $TicketKey
    Join-Path $StateRoot "$TicketKey.json"
}

function Get-LockPath {
    param([Parameter(Mandatory)][string]$StateRoot, [Parameter(Mandatory)][string]$TicketKey)
    Test-SafeTicketKey $TicketKey
    Join-Path $StateRoot "$TicketKey.lock"
}

function New-TicketState {
    <# Returns a fresh in-memory state object. Does NOT write to disk — call Set-TicketState yourself. #>
    param([Parameter(Mandatory)][string]$TicketKey, [string]$PlanRevision = '')
    [ordered]@{
        schemaVersion     = 1
        runId             = [guid]::NewGuid().ToString()
        ticketKey         = $TicketKey
        status            = 'active'      # active | paused | cancelled
        pauseReason       = $null
        planRevision      = $PlanRevision
        devinSessionUrl   = $null
        pullRequest       = $null          # @{ owner=''; repo=''; number=0 }
        lastProcessed     = [ordered]@{ headSha = $null; baseSha = $null }   # only advances once the gate actually passes
        lastObserved      = [ordered]@{ headSha = $null; baseSha = $null; devinMessageHash = $null }   # advances every tick regardless of gate result — used to detect "did anything actually change since we last looked"
        lastGateResult    = $null          # 'PASSED' | 'FAILED' | $null
        lastDisagreement  = $null          # free-text summary of the last round's open disagreement, so the next round can compare against it
        pendingSendIntent = $null          # @{ id; channel; summary; createdAt }
        rounds            = [ordered]@{ diffReviewRoundTrips = 0; disagreementStreak = 0; transientRetries = 0 }
        heartbeat         = [ordered]@{ lastTickAt = $null; lastSuccessAt = $null; lastFailure = $null }
        createdAt         = (Get-Date).ToUniversalTime().ToString('o')
    }
}

function Get-TicketState {
    <# Returns $null if no state file exists yet — callers decide whether that means "create one" or "error." #>
    param([Parameter(Mandatory)][string]$StateRoot, [Parameter(Mandatory)][string]$TicketKey)
    $path = Get-StatePath -StateRoot $StateRoot -TicketKey $TicketKey
    if (!(Test-Path -LiteralPath $path)) { return $null }
    $raw = Get-Content -LiteralPath $path -Raw -Encoding utf8
    $state = $raw | ConvertFrom-Json -Depth 10 -AsHashtable
    foreach ($required in 'schemaVersion', 'ticketKey', 'status', 'lastProcessed', 'lastObserved', 'rounds', 'heartbeat') {
        if (!$state.ContainsKey($required)) { throw "State file $path is missing required key '$required'. Refusing to use a malformed state file." }
    }
    $state
}

function Set-TicketState {
    <# Atomic: write to a sibling temp file, then [IO.File]::Replace onto the real path (true atomic replace on NTFS). #>
    param([Parameter(Mandatory)][string]$StateRoot, [Parameter(Mandatory)][string]$TicketKey, [Parameter(Mandatory)]$State)
    [IO.Directory]::CreateDirectory($StateRoot) | Out-Null
    $path = Get-StatePath -StateRoot $StateRoot -TicketKey $TicketKey
    $tmp = "$path.tmp-$([guid]::NewGuid().ToString('N').Substring(0,8))"
    ($State | ConvertTo-Json -Depth 10) | Set-Content -LiteralPath $tmp -Encoding utf8 -NoNewline
    if (Test-Path -LiteralPath $path) {
        # Pass a true .NET null for the "no backup file" parameter, not PowerShell's $null, which can bind
        # ambiguously to a string parameter in method-call contexts.
        [IO.File]::Replace($tmp, $path, [NullString]::Value)
    } else {
        [IO.File]::Move($tmp, $path)
    }
}

# ---- pure in-memory mutators: no disk I/O. Caller persists with one Set-TicketState call. ----

function Set-TicketStatusInMemory {
    param([Parameter(Mandatory)]$State, [Parameter(Mandatory)][ValidateSet('active', 'paused', 'cancelled')][string]$Status, [string]$Reason)
    $State.status = $Status
    $State.pauseReason = if ($Status -eq 'active') { $null } else { $Reason }
    $State
}

function Add-SendIntentInMemory {
    <#
    Records "about to send this" in memory. The CALLER is responsible for persisting this with
    Set-TicketState BEFORE actually attempting the send — not after — so a crash mid-send still
    leaves a durable record of exactly what was supposed to go out. Stores the FULL content (not
    a truncated summary), because a retry/reconciliation needs to be able to resend the exact text.
    #>
    param([Parameter(Mandatory)]$State, [Parameter(Mandatory)][ValidateSet('devin', 'github')][string]$Channel, [Parameter(Mandatory)][string]$Content)
    if ($State.pendingSendIntent) {
        throw "State already has an unresolved send intent ($($State.pendingSendIntent.id)). Reconcile it before starting another."
    }
    $State.pendingSendIntent = [ordered]@{
        id = [guid]::NewGuid().ToString(); channel = $Channel; content = $Content
        createdAt = (Get-Date).ToUniversalTime().ToString('o')
    }
    $State.pendingSendIntent.id
}

function Clear-SendIntentInMemory {
    <# Call only once the channel itself has confirmed the send (or the caller has decided to abandon the intent after reconciliation). #>
    param([Parameter(Mandatory)]$State, [Parameter(Mandatory)][string]$IntentId)
    if (!$State.pendingSendIntent -or $State.pendingSendIntent.id -ne $IntentId) {
        throw "No matching pending send intent $IntentId. Reconcile against the channel before clearing."
    }
    $State.pendingSendIntent = $null
    $State
}

function Set-HeartbeatInMemory {
    param([Parameter(Mandatory)]$State, [switch]$Success, [string]$Failure)
    $now = (Get-Date).ToUniversalTime().ToString('o')
    $State.heartbeat.lastTickAt = $now
    if ($Success) { $State.heartbeat.lastSuccessAt = $now }
    if ($Failure) { $State.heartbeat.lastFailure = $Failure }
    $State
}

# ---- tick lock: the returned handle IS the lock. Keep it open until Exit-TickLock. ----

function Enter-TickLock {
    <# Returns an open [IO.FileStream] on success, or $null if another tick holds the lock. #>
    param([Parameter(Mandatory)][string]$StateRoot, [Parameter(Mandatory)][string]$TicketKey, [int]$StaleAfterMinutes = 15)
    [IO.Directory]::CreateDirectory($StateRoot) | Out-Null
    $lockPath = Get-LockPath -StateRoot $StateRoot -TicketKey $TicketKey
    try {
        $item = Get-Item -LiteralPath $lockPath -ErrorAction Stop
        $age = (Get-Date) - $item.LastWriteTime
        if ($age.TotalMinutes -lt $StaleAfterMinutes) { return $null }
        Write-Warning "Lock for $TicketKey is $([int]$age.TotalMinutes) min old (stale threshold $StaleAfterMinutes). Reclaiming; treating the previous tick as crashed."
        Remove-Item -LiteralPath $lockPath -Force -ErrorAction SilentlyContinue
    } catch [Management.Automation.ItemNotFoundException] {
        # No lock file (the common case) — fall through to acquire. Also covers the file vanishing
        # between an existence check and here, e.g. the previous holder just released it.
    }
    $fs = $null
    try {
        # CreateNew (not Create) + FileShare::None: atomically fails if another process just won the race. The open
        # handle is the lock itself — do not Dispose it here; return it for the caller to hold for the whole tick.
        $fs = [IO.File]::Open($lockPath, [IO.FileMode]::CreateNew, [IO.FileAccess]::Write, [IO.FileShare]::None)
        $writer = [IO.StreamWriter]::new($fs)
        $writer.Write("pid=$PID`nstarted=$((Get-Date).ToUniversalTime().ToString('o'))")
        $writer.Flush()
        $fs
    } catch [IO.IOException] {
        if ($fs) { $fs.Dispose() }
        $null   # lost the race for CreateNew
    } catch {
        if ($fs) { $fs.Dispose() }
        throw
    }
}

function Exit-TickLock {
    param([Parameter(Mandatory)][string]$StateRoot, [Parameter(Mandatory)][string]$TicketKey, $LockHandle)
    if ($LockHandle) { $LockHandle.Dispose() }
    Remove-Item -LiteralPath (Get-LockPath -StateRoot $StateRoot -TicketKey $TicketKey) -Force -ErrorAction SilentlyContinue
}

Export-ModuleMember -Function New-TicketState, Get-TicketState, Set-TicketState, `
    Set-TicketStatusInMemory, Add-SendIntentInMemory, Clear-SendIntentInMemory, Set-HeartbeatInMemory, `
    Enter-TickLock, Exit-TickLock
