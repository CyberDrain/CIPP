function Invoke-ListAccountMonitorDetections {
    <#
    .FUNCTIONALITY
        Entrypoint,AnyTenant
    .ROLE
        Identity.User.Read
    .SYNOPSIS
        Lists the accounts Account Monitoring flagged in a tenant.
    .DESCRIPTION
        Lists every Account Monitoring detection for one tenant, or for every tenant with tenantFilter=AllTenants: the flagged account, its level and score, when it was first and last flagged, what was found, the BEC case that was started and the remediation actions CIPP took automatically. These checks are automatic; nobody at CyberDrain reviews flagged accounts.
    #>
    [CmdletBinding()]
    param($Request, $TriggerMetadata)

    $TenantFilter = $Request.Query.tenantFilter ?? 'AllTenants'

    try {
        $Rules = [System.IO.File]::ReadAllText((Join-Path $env:CIPPRootPath 'Config\AccountMonitorRules.json')) | ConvertFrom-Json
        $Labels = $Rules.labels
        $Table = Get-CIPPTable -TableName 'AccountMonitorDetections'
        # Get-Tenants only returns the tenants the caller may see, so All Tenants stays within their scope
        $Tenants = @{}
        foreach ($Tenant in Get-Tenants -IncludeErrors) { $Tenants[[string]$Tenant.customerId] = $Tenant.defaultDomainName }
        $Rows = if ($TenantFilter -eq 'AllTenants') {
            Get-CIPPAzDataTableEntity @Table
        } else {
            $CustomerId = (Get-CIPPTenantPartitionKey -TenantFilter $TenantFilter).Primary
            Get-CIPPAzDataTableEntity @Table -Filter "PartitionKey eq '$($CustomerId -replace "'", "''")'"
        }
        $Body = @(foreach ($Row in $Rows) {
                if (-not $Tenants.ContainsKey([string]$Row.PartitionKey)) { continue }
                [pscustomobject]@{
                    Tenant            = $Tenants[[string]$Row.PartitionKey]
                    UserPrincipalName = $Row.UserPrincipalName
                    UserId            = $Row.UserId
                    Level             = $Row.Level
                    Score             = $Row.Score
                    FirstFlagged      = [datetimeoffset]::FromUnixTimeSeconds([long]$Row.Start).UtcDateTime.ToString('o')
                    LastFlagged       = [datetimeoffset]::FromUnixTimeSeconds([long]$Row.LastHit).UtcDateTime.ToString('o')
                    Start             = [long]$Row.Start
                    Findings          = @(foreach ($Rule in @([string]$Row.Rules | ConvertFrom-Json)) {
                            if ($Rule.Weight -gt 0) { [pscustomobject]@{ Rule = $Rule.Rule; Label = [string]$Labels.($Rule.Rule); Weight = $Rule.Weight; Count = $Rule.Count; Learning = $Rule.Learning -eq $true } }
                        })
                    Levels            = $Rules.levels
                    CaseId            = $Row.CaseId
                    Remediated        = [bool]$Row.RemediatedAt
                    # shaped like a BEC case's containment history, so the same component shows it
                    Remediation       = @(if ($Row.Remediation) {
                            $Results = @([string]$Row.Remediation | ConvertFrom-Json)
                            [pscustomobject]@{ At = $Row.RemediatedAt; By = 'Account Monitoring'; Actions = @($Results.Action | Select-Object -Unique); Results = $Results }
                        })
                }
            })
        $StatusCode = [HttpStatusCode]::OK
    } catch {
        $ErrorMessage = Get-CippException -Exception $_
        $Body = @{ Results = "Failed to list flagged accounts: $($ErrorMessage.NormalizedError)" }
        $StatusCode = [HttpStatusCode]::InternalServerError
    }

    return ([HttpResponseContext]@{
            StatusCode = $StatusCode
            Body       = $Body
        })
}
