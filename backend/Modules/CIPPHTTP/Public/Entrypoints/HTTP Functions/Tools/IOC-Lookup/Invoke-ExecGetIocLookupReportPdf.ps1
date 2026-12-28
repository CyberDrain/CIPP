function Invoke-ExecGetIocLookupReportPdf {
    <#
    .FUNCTIONALITY
        Entrypoint
    .ROLE
        Identity.User.Read
    .SYNOPSIS
        Download the IOC lookup report for one tenant as a PDF
    .DESCRIPTION
        Renders what an IOC lookup found in one tenant as a PDF for an executive reader: what was checked, whether there was activity, what happened, what is recommended and what the check covers.
    #>
    [CmdletBinding()]
    param($Request, $TriggerMetadata)

    $TenantFilter = $Request.Query.tenantFilter
    # The lookup to report on
    $Id = [string]$Request.Query.Id
    if (-not $TenantFilter -or $TenantFilter -eq 'AllTenants') {
        return ([HttpResponseContext]@{ StatusCode = [HttpStatusCode]::BadRequest; Body = 'The IOC lookup report is made for a single tenant' })
    }
    if ($Id -notmatch '^[0-9a-fA-F-]{36}$') {
        return ([HttpResponseContext]@{ StatusCode = [HttpStatusCode]::BadRequest; Body = 'Id is required' })
    }

    try {
        $Table = Get-CIPPTable -TableName 'IocLookups'
        $ResultTable = Get-CIPPTable -TableName 'IocLookupResults'
        # Get-Tenants only returns the tenants the caller may see
        $Tenant = Get-Tenants -TenantFilter $TenantFilter -IncludeErrors
        $Lookup = Get-CIPPAzDataTableEntity @Table -Filter "PartitionKey eq 'Lookup' and RowKey eq '$Id'"
        $State = if ($Tenant) { Get-CIPPAzDataTableEntity @ResultTable -Filter "PartitionKey eq '$Id' and RowKey eq 'T|$($Tenant.customerId)'" }
        if (-not $Lookup -or -not $State) {
            return ([HttpResponseContext]@{ StatusCode = [HttpStatusCode]::NotFound; Body = 'This lookup has no result for this tenant' })
        }

        $Events = [System.Collections.Generic.List[object]]::new()
        foreach ($Row in Get-CIPPAzDataTableEntity @ResultTable -Filter "PartitionKey eq '$Id' and RowKey ge 'M|$($Tenant.customerId)|' and RowKey lt 'M|$($Tenant.customerId)|~'") { $Events.Add($Row) }
        $Events.Sort([System.Comparison[object]] { param($A, $B) [string]::CompareOrdinal([string]$B.Time, [string]$A.Time) })

        $TenantName = Get-CippReportTenantName -TenantFilter $TenantFilter -BrandingPresetId ''
        $Tree = Build-CippIocLookupReportTree -Data @{
            TenantName = $TenantName
            DateFormat = (Get-CippReportDateFormat)
            Lookup     = @{ Name = [string]$Lookup.Name; LookedFor = (Get-CippIocIndicatorSummary -Indicators @([string]$Lookup.Indicators | ConvertFrom-Json)); StartDate = [string]$Lookup.StartDate; EndDate = [string]$Lookup.EndDate }
            State      = @{ Level = [string]$State.Level; AccountsReached = [int]$State.AccountsReached; AccountsTried = [int]$State.AccountsTried; AppsInstalled = [int]$State.AppsInstalled; Checks = @(if ($State.Checks) { [string]$State.Checks | ConvertFrom-Json }) }
            Events     = @($Events)
        }

        $Bytes = ConvertTo-CippReportPdf -Blocks $Tree.Blocks -Variables $Tree.Variables -TenantName $TenantName -TenantFilter $TenantFilter -ReportName 'Security Advisory Check'
        $FileName = ConvertTo-CippReportFileName -Name "Security_Advisory_Check_$TenantFilter" -Extension 'pdf'
        return ([HttpResponseContext]@{
                StatusCode  = [HttpStatusCode]::OK
                ContentType = 'application/pdf'
                Headers     = @{ 'Content-Disposition' = "inline; filename=`"$FileName`"" }
                Body        = $Bytes
            })
    } catch {
        $ErrorMessage = Get-CippException -Exception $_
        Write-LogMessage -Headers $Request.Headers -API $TriggerMetadata.FunctionName -tenant $TenantFilter -message "Failed to render the IOC lookup report: $($ErrorMessage.NormalizedError)" -Sev 'Error' -LogData $ErrorMessage
        return ([HttpResponseContext]@{ StatusCode = [HttpStatusCode]::InternalServerError; Body = "Error: $($ErrorMessage.NormalizedError)" })
    }
}
