#requires -Version 7.3
<#
.SYNOPSIS
Registers a Windows Scheduled Task that runs copilot-tick.ps1 every 5
minutes for one ticket.
.DESCRIPTION
This script registers a Windows Scheduled Task. For personal setup on macOS, see docs/mac-setup.md.

DO NOT RUN THIS until the pilot checklist in docs/work-setup.md and the
design doc's "Pilot phase" section have actually passed, using the exact
command/identity/working directory this script registers — an interactive
test passing is not the same as this scheduled task working. Running this
before the pilot is confirmed just automates an unverified process.

The GitHub token is never embedded in the task definition — only the NAME
of an environment variable is, and copilot-tick.ps1 reads the value itself
from its own process environment at run time. Scheduled Task definitions
are readable by other processes/admins on the machine; a baked-in secret
there would be a real exposure. Set that env var on the account the task
runs as (a user-level env var persists across task runs under that
account) before registering.

One task per ticket, named after the ticket key, so tickets can be
started/stopped/removed independently.
#>
[CmdletBinding(SupportsShouldProcess, DefaultParameterSetName = 'Register')]
param(
    [Parameter(Mandatory, ParameterSetName = 'Register')]
    [Parameter(Mandatory, ParameterSetName = 'Unregister')]
    [string]$TicketKey,
    [Parameter(Mandatory, ParameterSetName = 'Register')][string]$StateRoot,
    [Parameter(Mandatory, ParameterSetName = 'Register')][string]$GitHubOwner,
    [Parameter(Mandatory, ParameterSetName = 'Register')][string]$GitHubRepo,
    [Parameter(Mandatory, ParameterSetName = 'Register')][string]$GitHubTokenEnvVar,
    [Parameter(ParameterSetName = 'Register')][int]$PRNumber,
    [Parameter(ParameterSetName = 'Register')][string]$DevinSessionUrl,
    [Parameter(ParameterSetName = 'Register')][string]$GateScriptPath,
    [Parameter(Mandatory, ParameterSetName = 'Unregister')][switch]$Unregister
)
$ErrorActionPreference = 'Stop'
$taskName = "ai-software-factory-$TicketKey"

if ($PSCmdlet.ParameterSetName -eq 'Unregister') {
    Unregister-ScheduledTask -TaskName $taskName -Confirm:$false -ErrorAction SilentlyContinue
    "Unregistered $taskName."
    return
}

if (![Environment]::GetEnvironmentVariable($GitHubTokenEnvVar, 'User')) {
    throw "User-level env var $GitHubTokenEnvVar is not set for this account. Set it (e.g. [Environment]::SetEnvironmentVariable('$GitHubTokenEnvVar', '<token>', 'User')) before registering — the task reads it at run time, this script never sees or stores the value."
}
# This check reads the registered User-scope value; it does NOT prove the scheduled task's own
# process will see it. A User env var set via SetEnvironmentVariable often doesn't reach processes
# until the next logon (Windows broadcasts the change, but running sessions don't always pick it
# up). Set it, then actually run the task once (or Get-ScheduledTaskInfo / check the state file
# after the first tick) before trusting this unattended — don't rely on this check alone.

$pwshPath = (Get-Command pwsh.exe).Source
$scriptPath = Join-Path $PSScriptRoot 'copilot-tick.ps1'

# -Argument takes ONE string of real CLI arguments to pwsh.exe -File, not a
# script block to evaluate — building that string by hand with embedded
# `$env:` expansion (the previous version of this script) produced invalid,
# and separately injectable, PowerShell. Each value is individually quoted
# using the real Win32 argv escaping rule: a run of backslashes immediately
# before a double quote must be doubled, or the trailing backslash escapes
# the closing quote and corrupts everything after it (e.g. a -StateRoot
# ending in "\" would otherwise break this).
function Quote([string]$Value) {
    $escaped = [regex]::Replace($Value, '(\\*)"', '$1$1\"')
    $escaped = [regex]::Replace($escaped, '(\\+)$', '$1$1')
    '"' + $escaped + '"'
}
$argParts = @(
    '-NoProfile', '-NonInteractive', '-File', (Quote $scriptPath),
    '-TicketKey', (Quote $TicketKey), '-StateRoot', (Quote $StateRoot),
    '-GitHubOwner', (Quote $GitHubOwner), '-GitHubRepo', (Quote $GitHubRepo),
    '-GitHubTokenEnvVar', (Quote $GitHubTokenEnvVar)
)
if ($PRNumber) { $argParts += @('-PRNumber', $PRNumber) }
if ($DevinSessionUrl) { $argParts += @('-DevinSessionUrl', (Quote $DevinSessionUrl)) }
if ($GateScriptPath) { $argParts += @('-GateScriptPath', (Quote $GateScriptPath)) }
$argString = $argParts -join ' '

$action = New-ScheduledTaskAction -Execute $pwshPath -Argument $argString -WorkingDirectory $PSScriptRoot
# Windows Task Scheduler has no clean "repeat forever" flag on an -Once trigger;
# a long finite duration is the common, documented workaround. Re-register (or
# extend) before this expires if the ticket is still active that long.
$trigger = New-ScheduledTaskTrigger -Once -At (Get-Date).AddMinutes(1) -RepetitionInterval (New-TimeSpan -Minutes 5) -RepetitionDuration (New-TimeSpan -Days 3650)
$settings = New-ScheduledTaskSettingsSet -MultipleInstances IgnoreNew -StartWhenAvailable -DontStopOnIdleEnd

Register-ScheduledTask -TaskName $taskName -Action $action -Trigger $trigger -Settings $settings -Description "AI software factory tick for $TicketKey" -Force | Out-Null
"Registered $taskName — runs every 5 minutes starting in ~1 minute. Verify it actually ran (Get-ScheduledTaskInfo -TaskName '$taskName') and check $StateRoot\$TicketKey.json before trusting it. Unregister with: -TicketKey $TicketKey -Unregister"
