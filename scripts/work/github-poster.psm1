#requires -Version 7.3
<#
.SYNOPSIS
The ONLY module allowed to write to GitHub. Everything else (github-client.psm1)
is read-only by construction.
.DESCRIPTION
This module only ever needs a COMMENT-scoped token — it never pushes code
(Devin pushes to its own feature branch with its own identity) and must
never be handed a token that can push to a protected branch or merge.
Verify that scope empirically in the pilot before relying on it (see the
design doc's pilot phase). This module never decides WHAT to say — it only
sends text it's given, after the caller has already validated it.
#>

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

function Add-PullRequestComment {
    param(
        [Parameter(Mandatory)][string]$Owner, [Parameter(Mandatory)][string]$Repo, [Parameter(Mandatory)][int]$Number,
        [Parameter(Mandatory)][string]$Body, [Parameter(Mandatory)][string]$Token, [string]$ApiBase = 'https://api.github.com'
    )
    Invoke-RestMethod -Method Post -Uri "$ApiBase/repos/$Owner/$Repo/issues/$Number/comments" -Headers @{
        Authorization          = "Bearer $Token"
        Accept                 = 'application/vnd.github+json'
        'X-GitHub-Api-Version' = '2022-11-28'
    } -Body (@{ body = $Body } | ConvertTo-Json) -ContentType 'application/json'
}

Export-ModuleMember -Function Add-PullRequestComment
