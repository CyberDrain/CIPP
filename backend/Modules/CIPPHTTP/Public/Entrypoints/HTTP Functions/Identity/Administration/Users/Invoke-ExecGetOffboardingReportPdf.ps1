function Invoke-ExecGetOffboardingReportPdf {
    <#
    .FUNCTIONALITY
        Entrypoint
    .ROLE
        Identity.User.Read
    .SYNOPSIS
        Download the customer report of a finished user offboarding
    .DESCRIPTION
        Server-renders one user's finished offboarding as application/pdf bytes: the actions that
        completed, and the ones that failed with the message they ended with. Reads the stored progress
        of the run (the rows ListOffboardingProgress returns), which is kept for 30 days, and never
        touches the tenant. Uses the branding preset chosen for the offboarding report.
    #>
    [CmdletBinding()]
    param($Request, $TriggerMetadata)

    $APIName = $TriggerMetadata.FunctionName
    $TenantFilter = $Request.Query.tenantFilter ?? $Request.Body.tenantFilter
    # RowKey of the offboarding task to report on
    $TaskId = [string]($Request.Query.TaskId ?? $Request.Body.TaskId)
    if (-not $TenantFilter -or -not $TaskId) {
        return ([HttpResponseContext]@{ StatusCode = [HttpStatusCode]::BadRequest; Body = 'A tenantFilter and a TaskId are required' })
    }

    try {
        $TaskTable = Get-CIPPTable -TableName 'ScheduledTasks'
        $Task = Get-CIPPAzDataTableEntity @TaskTable -Filter "PartitionKey eq 'ScheduledTask' and RowKey eq '$($TaskId -replace "'", "''")'" -Property PartitionKey, RowKey, Command, Tenant, Parameters, Reference
        # Access to tenantFilter was checked on the way in; the task must belong to that tenant. Stored
        # tenants may be a domain or a customerId, so each is compared by the tenant it resolves to.
        $TenantLookup = Get-CIPPTenantLookup
        $TenantKey = [string]($TenantLookup[[string]$TenantFilter].customerId ?? $TenantFilter)
        if (-not $Task -or $Task.Command -ne 'Invoke-CIPPOffboardingJob' -or [string]($TenantLookup[[string]$Task.Tenant].customerId ?? $Task.Tenant) -ne $TenantKey) {
            return ([HttpResponseContext]@{ StatusCode = [HttpStatusCode]::NotFound; Body = 'No offboarding with that id exists in this tenant.' })
        }
        $Parameters = $Task.Parameters | ConvertFrom-Json
        $Username = [string]$Parameters.Username
        $Row = if ($Parameters.DeploymentId) {
            foreach ($Candidate in @(Get-CIPPAsyncDeployment -JobId $Parameters.DeploymentId)) {
                if ($Candidate.Name -eq $Username -and $Candidate.Source -eq 'Offboarding') { $Candidate; break }
            }
        }
        # The task names its own progress row; a row of another tenant is reported the same way as none.
        if (-not $Row -or [string]($TenantLookup[[string]$Row.TenantFilter].customerId ?? $Row.TenantFilter) -ne $TenantKey) {
            return ([HttpResponseContext]@{
                    StatusCode = [HttpStatusCode]::NotFound
                    Body       = "No offboarding record was found for $Username. Offboarding records are kept for 30 days, after which the report is no longer available."
                })
        }
        if ($Row.Status -notin 'succeeded', 'failed') {
            return ([HttpResponseContext]@{
                    StatusCode = [HttpStatusCode]::BadRequest
                    Body       = "The offboarding of $Username has not finished yet. Download the report once it has finished."
                })
        }

        $BrandingPresetId = try { [string](Get-CIPPBrandingSettings -ReportDefaultsOnly).reportDefaults.offboarding } catch { '' }
        $TenantName = Get-CippReportTenantName -TenantFilter $TenantFilter -BrandingPresetId $BrandingPresetId

        $Report = Build-CippOffboardingReportTree -Data @{
            TenantName  = $TenantName
            DateFormat  = Get-CippReportDateFormat -BrandingPresetId $BrandingPresetId
            Username    = $Row.Name
            CompletedOn = $Row.LastUpdate
            Reference   = $Task.Reference
            Steps       = $Row.Steps
            Status      = $Row.Status
            Logs        = $Row.Logs
        }
        $Bytes = ConvertTo-CippReportPdf -Blocks $Report.Blocks -Variables $Report.Variables -TenantName $TenantName -TenantFilter $TenantFilter -ReportName 'Offboarding Report' -BrandingPresetId $BrandingPresetId
        $FileName = ConvertTo-CippReportFileName -Name "Offboarding_Report_$($Row.Name)" -Extension 'pdf'
        return ([HttpResponseContext]@{
                StatusCode  = [HttpStatusCode]::OK
                ContentType = 'application/pdf'
                Headers     = @{ 'Content-Disposition' = "inline; filename=`"$FileName`"" }
                Body        = $Bytes
            })
    } catch {
        $ErrorMessage = Get-CippException -Exception $_
        Write-LogMessage -Headers $Request.Headers -API $APIName -tenant $TenantFilter -message "Failed to render the offboarding report for task $TaskId : $($ErrorMessage.NormalizedError)" -Sev 'Error' -LogData $ErrorMessage
        return ([HttpResponseContext]@{ StatusCode = [HttpStatusCode]::InternalServerError; Body = "Error: $($ErrorMessage.NormalizedError)" })
    }
}
