function Invoke-ListDefenderDetectionRules {
    <#
    .FUNCTIONALITY
        Entrypoint,TenantGroup
    .ROLE
        Security.Defender.Read
    .DESCRIPTION
        Lists the Microsoft Defender XDR custom detection rules of a tenant: what each does, its severity, how often it runs, whether it is on, off or switched off by Microsoft, who made it and its advanced hunting query. Only the rules are read, never query results or alerts. A single tenant is read live from Microsoft Graph unless UseReportDB is set. AllTenants and tenant groups read the reporting database cache for the caller's permitted tenants.
    #>
    [CmdletBinding()]
    param($Request, $TriggerMetadata)

    $TenantFilter = $Request.Query.tenantFilter
    # Serve a single tenant from the reporting database cache instead of live Microsoft Graph.
    $UseReportDB = $Request.Query.UseReportDB -eq $true

    if (-not $TenantFilter) {
        return ([HttpResponseContext]@{
                StatusCode = [HttpStatusCode]::BadRequest
                Body       = @{ Results = 'tenantFilter is required' }
            })
    }

    if (-not $UseReportDB -and $TenantFilter -ne 'AllTenants') {
        try {
            $Body = @(foreach ($Rule in (Get-CIPPDefenderDetectionRule -TenantFilter $TenantFilter)) {
                    $Rule.Tenant = $TenantFilter
                    $Rule
                })
            $StatusCode = [HttpStatusCode]::OK
        } catch {
            $ErrorMessage = Get-CippException -Exception $_
            $Message = "Failed to read the custom detections: $($ErrorMessage.NormalizedError)"
            Write-LogMessage -headers $Request.Headers -API 'ListDefenderDetectionRules' -tenant $TenantFilter -message $Message -sev Error -LogData $ErrorMessage
            $Body = @{ Results = $Message }
            $StatusCode = Get-CippErrorStatusCode -ErrorRecord $_
        }
        return ([HttpResponseContext]@{
                StatusCode = $StatusCode
                Body       = $Body
            })
    }

    $ManualPagination = $Request.Query.manualPagination -eq $true
    $StampTenant = $TenantFilter -ne 'AllTenants' -or -not $ManualPagination
    $Tally = @{ Total = 0; Failed = 0 }
    $ReadRules = {
        param($Tenant)
        try {
            $Rows = @(if ($TenantFilter -eq 'AllTenants') {
                    Get-CIPPDbItem -Partition $Tenant -Type 'DefenderDetectionRules'
                } else {
                    Get-CIPPDbItem -TenantFilter $Tenant -Type 'DefenderDetectionRules'
                })
            if ($Rows.Count -eq 0) {
                throw [System.Management.Automation.ItemNotFoundException]::new("No custom detections cached for $Tenant. Sync the report data first.")
            }
            $Count = $null
            $Rules = @(foreach ($Row in $Rows) {
                    if ($Row.RowKey -eq 'DefenderDetectionRules-Count') {
                        if ($null -ne $Row.DataCount) { $Count = [int]$Row.DataCount }
                        continue
                    }
                    $Rule = [CIPP.CippJson]::ConvertFromJson($Row.Data, $null)
                    if ($Rule -isnot [pscustomobject] -or -not $Rule.id) { throw "A cached custom detection row for $Tenant could not be read" }
                    $Rule.PSObject.Properties.Add([psnoteproperty]::new('CacheTimestamp', $Row.Timestamp))
                    if ($StampTenant) { $Rule.PSObject.Properties.Add([psnoteproperty]::new('Tenant', $Tenant)) }
                    $Rule
                })
            if ($null -eq $Count -or $Count -ne $Rules.Count) { throw "The custom detection cache for $Tenant is incomplete. Sync the report data again." }
            $Tally.Total++
            $Rules
        } catch [System.Management.Automation.ItemNotFoundException] {
            if (-not $StampTenant) {
                $Tally.Total++
                $Tally.Failed++
            }
            throw
        } catch {
            $Tally.Total++
            $Tally.Failed++
            throw
        }
    }

    try {
        if ($ManualPagination) {
            $Body = Get-CIPPReportPage -TenantFilter $TenantFilter -Type 'DefenderDetectionRules' -PageSize ($Request.Query.PageSize -as [int]) -ContinuationToken $Request.Query.nextLink -Report $ReadRules
        } elseif ($TenantFilter -eq 'AllTenants') {
            $Body = [System.Collections.Generic.List[object]]::new()
            foreach ($Tenant in (Get-Tenants -IncludeErrors).defaultDomainName) {
                if (-not $Tenant) { continue }
                try {
                    foreach ($Rule in (& $ReadRules $Tenant)) {
                        $Body.Add($Rule)
                    }
                } catch [System.Management.Automation.ItemNotFoundException] {
                    continue
                } catch {
                    Write-LogMessage -API 'ListDefenderDetectionRules' -tenant $Tenant -message "Failed to read cached custom detections: $($_.Exception.Message)" -sev Warning
                }
            }
        } else {
            $Body = @(& $ReadRules $TenantFilter)
        }
        $StatusCode = Get-CippBulkStatusCode -Total $Tally.Total -Failed $Tally.Failed
        if ($StatusCode -eq [HttpStatusCode]::InternalServerError -and $ManualPagination -and $Body.Metadata.nextLink) {
            $StatusCode = [HttpStatusCode]::MultiStatus
        }
        if ($StatusCode -eq [HttpStatusCode]::InternalServerError) {
            $Body = @{ Results = 'Failed to read the cached custom detections for any tenant' }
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
