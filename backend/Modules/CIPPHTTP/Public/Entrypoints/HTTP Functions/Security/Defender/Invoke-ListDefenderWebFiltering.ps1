function Invoke-ListDefenderWebFiltering {
    <#
    .FUNCTIONALITY
        Entrypoint,TenantGroup
    .ROLE
        Security.Defender.Read
    .DESCRIPTION
        Lists the Microsoft Defender web content filtering policies of a tenant, whoever made them: the blocked and audited website categories, the device groups they cover, who made them and when they last changed. A single tenant is read live from Defender unless UseReportDB is set. AllTenants and tenant groups read the reporting database cache for the caller's permitted tenants, which holds the tenants CIPP has collected.
    #>
    [CmdletBinding()]
    param($Request, $TriggerMetadata)

    $TenantFilter = $Request.Query.tenantFilter
    # Serve a single tenant from the reporting database cache instead of live Defender.
    $UseReportDB = $Request.Query.UseReportDB -eq $true

    if (-not $TenantFilter) {
        return ([HttpResponseContext]@{
                StatusCode = [HttpStatusCode]::BadRequest
                Body       = @{ Results = 'tenantFilter is required' }
            })
    }

    $Names = @{}
    foreach ($Category in Get-CIPPDefenderWebCategory) { $Names[[int]$Category.id] = $Category.name }
    $ToRows = {
        param($Tenant, $Policies)
        foreach ($Policy in $Policies) {
            [pscustomobject]@{
                Tenant            = $Tenant
                policyName        = $Policy.PolicyName
                blockedCategories = @(foreach ($Id in $Policy.BlockedCategoryIds) { $Names[[int]$Id] ?? "Unknown ($Id)" })
                auditedCategories = @(foreach ($Id in $Policy.AuditCategoryIds) { $Names[[int]$Id] ?? "Unknown ($Id)" })
                scope             = if (@($Policy.RbacGroupIds).Count) { @($Policy.RbacGroupIds) -join ', ' } else { 'All devices' }
                createdBy         = $Policy.CreatedBy
                lastUpdateTime    = $Policy.LastUpdateTime
                managedByBaseline = [string]::Equals($Policy.PolicyName, 'CIPP Web Content Filtering', [StringComparison]::Ordinal)
            }
        }
    }

    if (-not $UseReportDB -and $TenantFilter -ne 'AllTenants') {
        try {
            $Read = Get-CIPPDefenderWebFilteringPolicy -TenantFilter $TenantFilter
            $Body = @(& $ToRows $TenantFilter $Read.policies)
            $StatusCode = [HttpStatusCode]::OK
        } catch {
            $ErrorMessage = Get-CippException -Exception $_
            $Message = "Failed to read the Defender web content filtering policies: $($ErrorMessage.NormalizedError)"
            Write-LogMessage -headers $Request.Headers -API 'ListDefenderWebFiltering' -tenant $TenantFilter -message $Message -sev Error -LogData $ErrorMessage
            $Body = @{ Results = $Message }
            $StatusCode = Get-CippErrorStatusCode -ErrorRecord $_
        }
        return ([HttpResponseContext]@{
                StatusCode = $StatusCode
                Body       = $Body
            })
    }

    $ManualPagination = $Request.Query.manualPagination -eq $true
    $Tally = @{ Total = 0; Failed = 0 }
    $ReadPolicies = {
        param($Tenant)
        $Rows = @(if ($TenantFilter -eq 'AllTenants') {
                Get-CIPPDbItem -Partition $Tenant -Type 'DefenderWebFiltering'
            } else {
                Get-CIPPDbItem -TenantFilter $Tenant -Type 'DefenderWebFiltering'
            })
        foreach ($Row in $Rows) {
            if ($Row.RowKey -eq 'DefenderWebFiltering-Count') { continue }
            $Stored = [CIPP.CippJson]::ConvertFromJson($Row.Data, $null)
            $Tally.Total++
            if ($Stored.status -ne 'ok') {
                $Tally.Failed++
                if ($TenantFilter -ne 'AllTenants') { throw "CIPP could not read the policies of $Tenant the last time it tried: $($Stored.error)" }
                return
            }
            foreach ($Entry in (& $ToRows $Tenant $Stored.policies)) {
                $Entry.PSObject.Properties.Add([psnoteproperty]::new('CacheTimestamp', $Row.Timestamp))
                $Entry
            }
            return
        }
        throw [System.Management.Automation.ItemNotFoundException]::new("No Defender web content filtering policies have been collected for $Tenant. Select Sync first. A tenant without Defender for Endpoint or Defender for Business has none to collect.")
    }

    try {
        if ($ManualPagination) {
            $Body = Get-CIPPReportPage -TenantFilter $TenantFilter -Type 'DefenderWebFiltering' -PageSize ($Request.Query.PageSize -as [int]) -ContinuationToken $Request.Query.nextLink -Report $ReadPolicies
        } elseif ($TenantFilter -eq 'AllTenants') {
            $Body = [System.Collections.Generic.List[object]]::new()
            foreach ($Tenant in (Get-Tenants -IncludeErrors).defaultDomainName) {
                if (-not $Tenant) { continue }
                try {
                    foreach ($Entry in (& $ReadPolicies $Tenant)) { $Body.Add($Entry) }
                } catch [System.Management.Automation.ItemNotFoundException] {
                    continue
                }
            }
        } else {
            $Body = @(& $ReadPolicies $TenantFilter)
        }
        $StatusCode = Get-CippBulkStatusCode -Total $Tally.Total -Failed $Tally.Failed
        if ($StatusCode -eq [HttpStatusCode]::InternalServerError -and $ManualPagination -and $Body.Metadata.nextLink) {
            $StatusCode = [HttpStatusCode]::MultiStatus
        }
        if ($StatusCode -eq [HttpStatusCode]::InternalServerError) {
            $Body = @{ Results = 'CIPP could not read the Defender web content filtering policies of any collected tenant. Select Sync to try again.' }
        } elseif ($StatusCode -eq [HttpStatusCode]::MultiStatus -and $ManualPagination) {
            $Body.Metadata.FailedTenants = $Tally.Failed
        }
    } catch {
        $Body = @{ Results = Get-NormalizedError -Message $_.Exception.Message }
        $StatusCode = Get-CippErrorStatusCode -ErrorRecord $_
    }

    return ([HttpResponseContext]@{
            StatusCode = $StatusCode
            Body       = $Body
        })
}
