function Get-CIPPAlertCloudPCHealth {
    <#
    .FUNCTIONALITY
        Entrypoint
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $false)]
        [Alias('input')]
        $InputValue,
        $TenantFilter
    )

    try {
        if (-not (Test-CIPPTenantHasWindows365 -TenantFilter $TenantFilter)) { return }
    } catch {
        Write-LogMessage -API 'Alerts' -tenant $TenantFilter -message "Could not read the licences of $TenantFilter to check its Cloud PCs: $($_.Exception.Message)" -sev Error
        return
    }

    try {
        $CloudPCs = New-GraphGetRequest -uri 'https://graph.microsoft.com/beta/deviceManagement/virtualEndpoint/cloudPCs?$select=id,displayName,userPrincipalName,status,gracePeriodEndDateTime,connectivityResult' -tenantid $TenantFilter -extraHeaders @{ Prefer = 'include-unknown-enum-members' }
        $AlertData = foreach ($CloudPC in $CloudPCs) {
            $Label = if ($CloudPC.userPrincipalName) { "Cloud PC $($CloudPC.displayName) of $($CloudPC.userPrincipalName)" } else { "Cloud PC $($CloudPC.displayName)" }
            if ($CloudPC.status -eq 'inGracePeriod') {
                $Ends = if ($CloudPC.gracePeriodEndDateTime) { ([datetime]$CloudPC.gracePeriodEndDateTime).ToUniversalTime().ToString('yyyy-MM-dd HH:mm') + ' UTC' } else { 'the end of its grace period' }
                [PSCustomObject]@{
                    Id                     = "$($CloudPC.id)-gracePeriod"
                    Message                = "$Label is in its grace period and will be deprovisioned, with everything on it deleted, on $Ends unless its licence or provisioning policy assignment is restored."
                    CloudPC                = $CloudPC.displayName
                    User                   = $CloudPC.userPrincipalName
                    Status                 = $CloudPC.status
                    GracePeriodEndDateTime = $CloudPC.gracePeriodEndDateTime
                    Tenant                 = $TenantFilter
                }
            } elseif ($CloudPC.status -eq 'failed') {
                [PSCustomObject]@{
                    Id                = "$($CloudPC.id)-failed"
                    Message           = "$Label failed to provision."
                    CloudPC           = $CloudPC.displayName
                    User              = $CloudPC.userPrincipalName
                    Status            = $CloudPC.status
                    Tenant            = $TenantFilter
                }
            }
            if ($CloudPC.connectivityResult.status -eq 'unavailable') {
                $Checks = @($CloudPC.connectivityResult.failedHealthCheckItems.displayName).Where({ $_ }) -join ', '
                [PSCustomObject]@{
                    Id                = "$($CloudPC.id)-connection"
                    Message           = "$Label fails its connection check$(if ($Checks) { ": $Checks" }), so its user cannot connect."
                    CloudPC           = $CloudPC.displayName
                    User              = $CloudPC.userPrincipalName
                    Status            = $CloudPC.status
                    FailedChecks      = $Checks
                    Tenant            = $TenantFilter
                }
            }
        }
        # Items key on Id (one per Cloud PC and finding); a UserPrincipalName property would merge a user's Cloud PCs into one alert
        Write-AlertTrace -cmdletName $MyInvocation.MyCommand -tenantFilter $TenantFilter -data $AlertData
    } catch {
        $ErrorMessage = Get-CippException -Exception $_
        $Message = if ($ErrorMessage.NormalizedError -match 'Access is denied') { "CIPP can't read the Cloud PCs of $TenantFilter yet. Refresh the tenant's permissions (CPV)." } else { "Failed to check the Cloud PCs of $($TenantFilter): $($ErrorMessage.NormalizedError)" }
        Write-LogMessage -API 'Alerts' -tenant $TenantFilter -message $Message -sev Error -LogData $ErrorMessage
    }
}
