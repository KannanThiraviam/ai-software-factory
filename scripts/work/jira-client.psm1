#requires -Version 7.3
<#
.SYNOPSIS
Read-only Jira issue fetch. Supports both Jira Cloud (email + API token,
Basic auth) and Jira Data Center/Server (PAT, Bearer auth) — which one
applies is an open item the pilot must confirm; don't assume Cloud.
#>

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

function Get-JiraIssue {
    param(
        [Parameter(Mandatory)][string]$BaseUrl,
        [Parameter(Mandatory)][string]$IssueKey,
        [Parameter(Mandatory)][ValidateSet('Cloud', 'DataCenter')][string]$DeploymentType,
        [string]$Email,          # required when DeploymentType = Cloud
        [string]$ApiToken,       # Cloud: API token. DataCenter: PAT.
        [string[]]$Fields = @('summary', 'description', 'issuetype', 'status', 'labels')
    )
    $headers = @{ Accept = 'application/json' }
    if ($DeploymentType -eq 'Cloud') {
        if (!$Email) { throw 'Email is required for Jira Cloud Basic auth.' }
        $pair = [Text.Encoding]::UTF8.GetBytes("$Email`:$ApiToken")
        $headers['Authorization'] = 'Basic ' + [Convert]::ToBase64String($pair)
    } else {
        $headers['Authorization'] = "Bearer $ApiToken"
    }
    $fieldParam = [uri]::EscapeDataString(($Fields -join ','))
    $safeIssueKey = [uri]::EscapeDataString($IssueKey)
    $uri = "$BaseUrl/rest/api/2/issue/$safeIssueKey`?fields=$fieldParam"
    $issue = Invoke-RestMethod -Method Get -Uri $uri -Headers $headers

    [ordered]@{
        Key         = $issue.key
        Summary     = $issue.fields.summary
        Description = $issue.fields.description
        Type        = $issue.fields.issuetype.name
        Status      = $issue.fields.status.name
        Labels      = $issue.fields.labels
        Url         = "$BaseUrl/browse/$($issue.key)"
    }
}

Export-ModuleMember -Function Get-JiraIssue
