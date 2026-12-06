#requires -Version 7.3
<#
.SYNOPSIS
Read-only GitHub REST calls for PR/commit discovery.
.DESCRIPTION
Deliberately contains no write operations. Posting (comments, etc.) lives
only in github-poster.psm1 — a separate, narrowly-scoped file, by design:
the code that decides what's happening and the code that's allowed to
speak are not the same module.
#>

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

function Invoke-GitHubGet {
    param([Parameter(Mandatory)][string]$Path, [Parameter(Mandatory)][string]$Token, [string]$ApiBase = 'https://api.github.com')
    Invoke-RestMethod -Method Get -Uri "$ApiBase$Path" -Headers @{
        Authorization        = "Bearer $Token"
        Accept               = 'application/vnd.github+json'
        'X-GitHub-Api-Version' = '2022-11-28'
    }
}

function Get-PullRequest {
    param([Parameter(Mandatory)][string]$Owner, [Parameter(Mandatory)][string]$Repo, [Parameter(Mandatory)][int]$Number,
          [Parameter(Mandatory)][string]$Token, [string]$ApiBase = 'https://api.github.com')
    Invoke-GitHubGet -Path "/repos/$Owner/$Repo/pulls/$Number" -Token $Token -ApiBase $ApiBase
}

function Get-PullRequestHeadBase {
    <# Returns @{ HeadSha; BaseSha; BaseRef } read fresh from GitHub — never assume these from a local pull. #>
    param([Parameter(Mandatory)][string]$Owner, [Parameter(Mandatory)][string]$Repo, [Parameter(Mandatory)][int]$Number,
          [Parameter(Mandatory)][string]$Token, [string]$ApiBase = 'https://api.github.com')
    $pr = Get-PullRequest -Owner $Owner -Repo $Repo -Number $Number -Token $Token -ApiBase $ApiBase
    [ordered]@{
        HeadSha = $pr.head.sha
        BaseRef = $pr.base.ref
        BaseSha = $pr.base.sha
        Mergeable = $pr.mergeable
        MergeableState = $pr.mergeable_state
    }
}

function Get-PullRequestComments {
    <# Pages through ALL comments (GitHub defaults to 30/page) — reconciliation needs the full set, not just page 1. #>
    param([Parameter(Mandatory)][string]$Owner, [Parameter(Mandatory)][string]$Repo, [Parameter(Mandatory)][int]$Number,
          [Parameter(Mandatory)][string]$Token, [string]$ApiBase = 'https://api.github.com')
    $all = @()
    $page = 1
    do {
        # ${Number} and ${page} (braced), not $Number/$page: PowerShell's unbraced variable-name
        # scanner in a double-quoted string can consume a following "?" into the name, which threw
        # under Set-StrictMode here — confirmed empirically, not a theoretical concern.
        $batch = @(Invoke-GitHubGet -Path "/repos/$Owner/$Repo/issues/${Number}/comments?per_page=100&page=${page}" -Token $Token -ApiBase $ApiBase)
        $all += $batch
        $page++
    } while ($batch.Count -eq 100)
    $all
}

function Get-CombinedStatus {
    <# Trusted CI status for a specific SHA — use this, not the PR's cached state, when deciding readiness. #>
    param([Parameter(Mandatory)][string]$Owner, [Parameter(Mandatory)][string]$Repo, [Parameter(Mandatory)][string]$Sha,
          [Parameter(Mandatory)][string]$Token, [string]$ApiBase = 'https://api.github.com')
    Invoke-GitHubGet -Path "/repos/$Owner/$Repo/commits/$Sha/status" -Token $Token -ApiBase $ApiBase
}

function Get-BranchProtection {
    <#
    Best-effort read of branch protection for the base branch. Requires admin
    read on the repo; if the token lacks that scope this throws a 403/404 —
    treat that as "could not verify," not as "protection is off." A clean
    result from this call is still not proof that push/merge are actually
    denied for the specific automation identities in use — the pilot's job
    (design doc, "Push and merge denial are still unverified") is to attempt
    an actual denied push/merge with those identities against a controlled
    fixture, not just read this setting.
    #>
    param([Parameter(Mandatory)][string]$Owner, [Parameter(Mandatory)][string]$Repo, [Parameter(Mandatory)][string]$Branch,
          [Parameter(Mandatory)][string]$Token, [string]$ApiBase = 'https://api.github.com')
    $Branch = [uri]::EscapeDataString($Branch)
    try {
        Invoke-GitHubGet -Path "/repos/$Owner/$Repo/branches/$Branch/protection" -Token $Token -ApiBase $ApiBase
    } catch {
        Write-Warning "Could not read branch protection for $Owner/$Repo@$Branch (needs admin:read): $($_.Exception.Message). This does NOT mean protection is absent — verify manually."
        $null
    }
}

Export-ModuleMember -Function Get-PullRequest, Get-PullRequestHeadBase, Get-PullRequestComments, Get-CombinedStatus, Get-BranchProtection
