function Invoke-ExecGetPermissionsReportPdf {
    <#
    .FUNCTIONALITY
        Entrypoint
    .ROLE
        Sharepoint.Site.Read
    .DESCRIPTION
        Server-renders the SharePoint Permissions report as application/pdf bytes. Gathers the same shaped
        data the Permissions page uses (ListSharePointPermissions, from cached scan data), composes
        it through the shared CIPPSharp component kit (Build-CippPermissionsReportTree) and returns the
        finished PDF - the server-side replacement for the client react-pdf PermissionsReportButton.
    #>
    [CmdletBinding()]
    param($Request, $TriggerMetadata)

    $APIName = $TriggerMetadata.FunctionName

    try {
        $TenantFilter = $Request.Query.tenantFilter ?? $Request.Body.tenantFilter
        if ([string]::IsNullOrWhiteSpace($TenantFilter)) {
            return ([HttpResponseContext]@{ StatusCode = [HttpStatusCode]::BadRequest; Body = 'A tenantFilter is required' })
        }
        $BrandingPresetId = [string]($Request.Body.brandingPresetId ?? $Request.Query.brandingPresetId)
        $TenantName = Get-CippReportTenantName -TenantFilter $TenantFilter -BrandingPresetId $BrandingPresetId

        # Section switches from the export dialog; a section missing from the request stays in
        $Sections = @{
            tenantWide      = $Request.Body.sections.tenantWide -ne $false
            external        = $Request.Body.sections.external -ne $false
            fullControl     = $Request.Body.sections.fullControl -ne $false
            libraries       = $Request.Body.sections.libraries -ne $false
            recommendations = $Request.Body.sections.recommendations -ne $false
            appendix        = $Request.Body.sections.appendix -ne $false
        }
        # The same shaped data the Permissions page reads (from cached scan data).
        $Raw = Get-CIPPSharePointPermissionsReport -TenantFilter $TenantFilter
        $Report = Build-CippPermissionsReportTree -Data @{
            TenantName   = $TenantName
            summary      = $Raw.summary
            assignments  = $Raw.assignments
            skippedSites = $Raw.skippedSites
        } -Sections $Sections

        $Bytes = ConvertTo-CippReportPdf -Blocks $Report.Blocks -Variables $Report.Variables -TenantName $TenantName -TenantFilter $TenantFilter -ReportName 'Permissions Report' -BrandingPresetId $BrandingPresetId
        $FileName = ConvertTo-CippReportFileName -Name "Permissions_Report_$TenantFilter" -Extension 'pdf'
        return ([HttpResponseContext]@{
                StatusCode  = [HttpStatusCode]::OK
                ContentType = 'application/pdf'
                Headers     = @{ 'Content-Disposition' = "inline; filename=`"$FileName`"" }
                Body        = $Bytes
            })
    } catch {
        $ErrorMessage = Get-CippException -Exception $_
        Write-LogMessage -Headers $Request.Headers -API $APIName -message "Failed to render Permissions report: $($ErrorMessage.NormalizedError)" -Sev 'Error' -LogData $ErrorMessage
        return ([HttpResponseContext]@{ StatusCode = [HttpStatusCode]::InternalServerError; Body = "Error: $($ErrorMessage.NormalizedError)" })
    }
}
