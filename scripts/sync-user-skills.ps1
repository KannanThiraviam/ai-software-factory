#requires -Version 7.0
<#
.SYNOPSIS
Link this checkout's personal skills into the three user discovery paths —
cross-platform: Windows (Junction), macOS/Linux (SymbolicLink).
.DESCRIPTION
Run with -Check to verify the links without writing. Existing standalone
directories are moved intact to a timestamped backup before linking.
Keep this checkout in place while its skills are installed — on both
platforms the link points back at these files, so an edit to a skill here
is reflected at the user level immediately, with no re-run needed. A
re-run IS needed when a brand-new skill folder is added (it has no link
yet) or if a link is missing/wrong. $IsWindows / $IsMacOS / $IsLinux are
PowerShell 6+ automatic variables, available identically on every platform
`pwsh` runs on — this script doesn't need to special-case macOS vs Linux,
only Windows vs "everything with real symlinks."
#>
[CmdletBinding()]
param([switch]$Check)

$ErrorActionPreference = 'Stop'
$linkType = if ($IsWindows) { 'Junction' } else { 'SymbolicLink' }
$sourceRoot = (Get-Item -LiteralPath (Join-Path $PSScriptRoot '../skills')).FullName
$skills = @(Get-ChildItem -LiteralPath $sourceRoot -Directory)
if (!$skills.Count) { throw "No skills found in $sourceRoot" }
$backupRoot = Join-Path $HOME ('.local/state/ai-software-factory/skill-backups/' + [guid]::NewGuid())
$pending = @(
    foreach ($skill in $skills) {
        if ($skill.LinkType -or !(Test-Path -LiteralPath (Join-Path $skill.FullName 'SKILL.md') -PathType Leaf)) {
            throw "Invalid skill source $($skill.FullName)"
        }
        foreach ($client in '.agents', '.claude', '.codex') {
            $root = [IO.Path]::GetFullPath((Join-Path $HOME "$client/skills"))
            $path = Join-Path $root $skill.Name
            $item = Get-Item -LiteralPath $path -Force -ErrorAction SilentlyContinue
            if ($item -and $item.LinkType -eq $linkType -and $item.LinkTarget -eq $skill.FullName) { continue }
            if ($item -and ($item.LinkType -or !$item.PSIsContainer -or $item.Parent.FullName -ne $root)) {
                throw "Unexpected installation at $path. Inspect it before relinking."
            }
            [pscustomobject]@{ Path = $path; Source = $skill.FullName; Root = $root; Client = $client; Existing = [bool]$item }
        }
    }
)
if ($Check -and $pending.Count) { throw "Missing or divergent skill links:`n$($pending.Path -join [Environment]::NewLine)" }
foreach ($entry in $pending) {
    [IO.Directory]::CreateDirectory($entry.Root) | Out-Null
    $backup = Join-Path $backupRoot "$($entry.Client)/$([IO.Path]::GetFileName($entry.Path))"
    if ($entry.Existing) {
        [IO.Directory]::CreateDirectory([IO.Path]::GetDirectoryName($backup)) | Out-Null
        [IO.Directory]::Move($entry.Path, $backup)
        Write-Verbose "Backed up $($entry.Path) to $backup"
    }
    try {
        New-Item -ItemType $linkType -Path $entry.Path -Target $entry.Source -ErrorAction Stop | Out-Null
    } catch {
        if ($entry.Existing -and !(Test-Path -LiteralPath $entry.Path)) {
            [IO.Directory]::Move($backup, $entry.Path)
        }
        throw
    }
}
if (Test-Path -LiteralPath $backupRoot) { "Original skills saved in $backupRoot" }
"$($skills.Count) shared skills across 3 discovery paths ($linkType). Links changed: $($pending.Count)."
