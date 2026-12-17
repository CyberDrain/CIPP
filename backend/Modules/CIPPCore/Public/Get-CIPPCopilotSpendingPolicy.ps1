function Get-CIPPCopilotSpendingPolicy {
    <#
    .SYNOPSIS
        Reads a tenant's Copilot spending policies with their services, groups, alerts and recipients.
    .DESCRIPTION
        One list call plus one $batch for the child resources, which Graph cannot expand.
    .FUNCTIONALITY
        Internal
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)]
        [string]$TenantFilter
    )

    $Base = 'https://graph.microsoft.com/beta/copilot/costManagement/spendingPolicies'
    $Policies = @(New-GraphGetRequest -uri $Base -tenantid $TenantFilter -AsApp $true)
    if ($Policies.Count -eq 0) { return @() }

    $Requests = foreach ($Policy in $Policies) {
        $Path = "/copilot/costManagement/spendingPolicies/$($Policy.id)"
        @{ id = "$($Policy.id)|services"; method = 'GET'; url = "$Path/serviceSettings" }
        @{ id = "$($Policy.id)|alerts"; method = 'GET'; url = "$Path/emailThresholdSettings" }
        @{ id = "$($Policy.id)|recipients"; method = 'GET'; url = "$Path/emailThresholdSettings/recipients?`$select=id,displayName,userPrincipalName" }
        if ($Policy.'@odata.type' -match 'selectedGroups') {
            @{ id = "$($Policy.id)|groups"; method = 'GET'; url = "$Path/microsoft.graph.selectedGroupsSpendingPolicy/assignedGroups?`$select=id,displayName" }
        }
    }
    $Responses = @{}
    foreach ($Response in @(New-GraphBulkRequest -tenantid $TenantFilter -Requests @($Requests) -asapp $true)) {
        $Status = $Response.status -as [int]
        # A policy with no alert configuration answers 404 here.
        if ($Status -ge 400 -and -not ($Status -eq 404 -and $Response.id -match '\|(alerts|recipients)$')) {
            throw "Could not read Copilot spending policy details ($($Response.id)): $($Response.body.error.message)"
        }
        $Responses[$Response.id] = if ($Status -lt 400) { $Response.body }
    }

    foreach ($Policy in $Policies) {
        $Services = @($Responses["$($Policy.id)|services"].value)
        $Alerts = $Responses["$($Policy.id)|alerts"]
        $Limits = foreach ($Quantity in $Policy.periodLimit, $Policy.perUserLimit) {
            if ($Quantity.'@odata.type' -match 'unlimited') { '' } else { "$($Quantity.value)" }
        }
        $Thresholds = foreach ($Threshold in $Alerts.thresholds) {
            if ($Threshold.'@odata.type' -match 'percentage') { "$($Threshold.value)%" } else { "$($Threshold.value)" }
        }
        [PSCustomObject]@{
            id                    = $Policy.id
            displayName           = $Policy.displayName
            scope                 = if ($Policy.'@odata.type' -match 'selectedGroups') { 'selectedGroups' } else { 'allUsers' }
            appliesTo             = if ($Policy.'@odata.type' -match 'selectedGroups') { 'Selected security groups' } else { 'All users' }
            status                = $Policy.status
            periodLimit           = $Limits[0]
            perUserLimit          = $Limits[1]
            periodLimitText       = if ($Limits[0] -eq '') { 'Unlimited' } else { "$($Limits[0]) credits" }
            perUserLimitText      = if ($Limits[1] -eq '') { 'Unlimited' } else { "$($Limits[1]) credits" }
            billingSubscriptionId = $Policy.billingInstrument.billingSubscriptionId
            billingResourceGroup  = $Policy.billingInstrument.billingResourceGroup
            billingRegion         = $Policy.billingInstrument.billingRegion
            billingProvisioning   = $Policy.billingInstrument.provisioningStatus
            billingMethods        = @(("$($Policy.billingMethods)" -split '\s*,\s*').Where({ $_ -and $_ -ne 'notSpecified' }))
            enabledServices       = @(foreach ($Service in $Services) { if ($Service.state -eq 'enabled') { $Service.serviceId } })
            disabledServices      = @(foreach ($Service in $Services) { if ($Service.state -eq 'disabled') { $Service.serviceId } })
            assignedGroups        = @(foreach ($Group in $Responses["$($Policy.id)|groups"].value) { @{ label = $Group.displayName; value = $Group.id } })
            alertsEnabled         = [bool]$Alerts.isEnabled
            alertThresholds       = @($Thresholds) -join ', '
            recipients            = @(foreach ($User in $Responses["$($Policy.id)|recipients"].value) { @{ label = $User.userPrincipalName ?? $User.displayName; value = $User.id } })
            etag                  = @($Services.parentEtag)[0]
            createdDateTime       = $Policy.createdDateTime
            createdBy             = $Policy.createdBy.user.displayName
            lastModifiedDateTime  = $Policy.lastModifiedDateTime
            lastModifiedBy        = $Policy.lastModifiedBy.user.displayName
        }
    }
}
