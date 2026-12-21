function Invoke-AddCopilotSpendingPolicy {
    <#
    .FUNCTIONALITY
        Entrypoint
    .ROLE
        Tenant.AI.ReadWrite
    .SYNOPSIS
        Creates or edits a Microsoft 365 Copilot spending policy
    .DESCRIPTION
        Creates a Copilot spending policy, or edits the one named by id: credit limits, governed services,
        assigned groups and alerts. An edit changes only the fields sent.
    #>
    [CmdletBinding()]
    param($Request, $TriggerMetadata)
    $APIName = $Request.Params.CIPPEndpoint
    $Headers = $Request.Headers
    $Body = $Request.Body
    $TenantFilter = $Body.tenantFilter
    # Id of the spending policy to edit; omit to create a new policy
    $PolicyId = $Body.id

    $Desired = @{}
    # Policy name: 10-64 characters, letters, digits and spaces only
    if ($null -ne $Body.displayName) { $Desired.displayName = "$($Body.displayName)".Trim() }
    # allUsers or selectedGroups; fixed once the policy exists
    if ($null -ne $Body.scope) { $Desired.scope = $Body.scope.value ?? $Body.scope }
    # Monthly Copilot credit limit for the whole policy; blank for unlimited
    if ($null -ne $Body.periodLimit) { $Desired.periodLimit = "$($Body.periodLimit)" }
    # Monthly Copilot credit limit per user; blank for unlimited
    if ($null -ne $Body.perUserLimit) { $Desired.perUserLimit = "$($Body.perUserLimit)" }
    # prepaidCredits and/or payAsYouGo
    if ($null -ne $Body.billingMethods) { $Desired.billingMethods = @(foreach ($Method in @($Body.billingMethods)) { $Method.value ?? $Method }) }
    # Azure subscription id, resource group and billing region (such as UnitedStates), required when adding payAsYouGo
    foreach ($Key in 'billingSubscriptionId', 'billingResourceGroup', 'billingRegion') {
        if ($null -ne $Body.$Key) { $Desired[$Key] = "$($Body.$Key)" }
    }
    # Service ids the policy governs, such as cowork or workIQ
    if ($null -ne $Body.enabledServices) { $Desired.enabledServices = @(foreach ($Service in @($Body.enabledServices)) { $Service.value ?? $Service }) }
    # Group ids the policy applies to (selectedGroups policies only)
    if ($null -ne $Body.assignedGroups) { $Desired.assignedGroups = @(foreach ($Group in @($Body.assignedGroups)) { $Group.value ?? $Group }) }
    # Send email alerts when a threshold is crossed
    if ($null -ne $Body.alertsEnabled) { $Desired.alertsEnabled = [bool]$Body.alertsEnabled }
    # Comma-separated thresholds: 80% for a share of the limit, 5000 for a number of credits
    if ($null -ne $Body.alertThresholds) { $Desired.alertThresholds = "$($Body.alertThresholds)" }
    # User ids or UPNs that receive the alert emails
    if ($null -ne $Body.recipients) { $Desired.recipients = @(foreach ($User in @($Body.recipients)) { $User.value ?? $User }) }

    try {
        $Current = if ($PolicyId) { @(Get-CIPPCopilotSpendingPolicy -TenantFilter $TenantFilter).Where({ $_.id -eq $PolicyId }, 'First')[0] }
        if ($PolicyId -and -not $Current) {
            throw [System.Management.Automation.ItemNotFoundException]::new("Spending policy $PolicyId was not found.")
        }
        $Name = $Desired.displayName ?? $Current.displayName
        $Changes = @(Set-CIPPCopilotSpendingPolicy -TenantFilter $TenantFilter -Current $Current -Desired $Desired)
        $Result = if ($Changes.Count) { "Spending policy '$Name': $($Changes -join '; ')" } else { "Spending policy '$Name' already matches - no changes made." }
        Write-LogMessage -headers $Headers -API $APIName -tenant $TenantFilter -message $Result -Sev 'Info'
        $StatusCode = [HttpStatusCode]::OK
    } catch {
        $ErrorMessage = Get-CippException -Exception $_
        $Result = "Failed to save spending policy '$Name': $($ErrorMessage.NormalizedError)"
        $StatusCode = Get-CippErrorStatusCode -ErrorRecord $_
        Write-LogMessage -headers $Headers -API $APIName -tenant $TenantFilter -message $Result -Sev $(if ($StatusCode -lt 500) { 'Warning' } else { 'Error' }) -LogData $ErrorMessage
    }

    return ([HttpResponseContext]@{
            StatusCode = $StatusCode
            Body       = @{ Results = $Result }
        })
}
