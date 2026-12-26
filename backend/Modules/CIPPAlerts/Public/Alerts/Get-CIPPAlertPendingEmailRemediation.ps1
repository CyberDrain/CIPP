function Get-CIPPAlertPendingEmailRemediation {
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

    # Only Defender for Office 365 Plan 2 investigates mail and waits for approval.
    if (-not (Test-CIPPStandardLicense -StandardName 'PendingEmailRemediation' -TenantFilter $TenantFilter -RequiredCapabilities 'THREAT_INTELLIGENCE', 'THREAT_INTELLIGENCE_GOV' -SkipLog)) { return }

    try {
        # Graph cannot filter on investigationState. A waiting action expires after a week, so 8 days of changed alerts holds every one.
        $Since = (Get-Date).ToUniversalTime().AddDays(-8).ToString('yyyy-MM-ddTHH:mm:ssZ')
        $Alerts = New-GraphGetRequest -uri "https://graph.microsoft.com/v1.0/security/alerts_v2?`$filter=serviceSource eq 'microsoftDefenderForOffice365' and lastUpdateDateTime ge $Since" -tenantid $TenantFilter
        $AlertData = foreach ($Alert in $Alerts) {
            if ($Alert.investigationState -ne 'pendingApproval') { continue }
            [PSCustomObject]@{
                Message     = "Email clean-up for '$($Alert.title)' is waiting for approval. Approve or reject it from the incident; it expires after a week."
                Title       = $Alert.title
                Severity    = $Alert.severity
                CreatedAt   = $Alert.createdDateTime
                IncidentID  = $Alert.incidentId
                IncidentUrl = $Alert.incidentWebUrl
                Tenant      = $TenantFilter
                Id          = $Alert.id
            }
        }
        Write-AlertTrace -cmdletName $MyInvocation.MyCommand -tenantFilter $TenantFilter -data $AlertData
    } catch {
        $ErrorMessage = Get-CippException -Exception $_
        Write-LogMessage -API 'Alerts' -tenant $TenantFilter -message "Could not check for email clean-up waiting for approval: $($ErrorMessage.NormalizedError)" -sev Error -LogData $ErrorMessage
    }
}
