function Invoke-ListAgentIdentities {
    <#
    .FUNCTIONALITY
        Entrypoint
    .ROLE
        Tenant.AI.Read
    .DESCRIPTION
        Lists the tenant's Entra Agent ID agent identities with their blueprint, sponsors, owners and lifecycle
        compliance (last attestation, compliance issues, governing policy). Last activity comes from the cached
        service principal sign-in activity report (Entra ID P1); idle time is measured from when that report was
        collected, so a stale cache never makes an agent look idle.
    #>
    [CmdletBinding()]
    param($Request, $TriggerMetadata)
    $APIName = $Request.Params.CIPPEndpoint
    $Headers = $Request.Headers
    $TenantFilter = $Request.Query.tenantFilter ?? $Request.Body.tenantFilter
    $IdleDays = 60

    if (-not $TenantFilter -or $TenantFilter -eq 'AllTenants') {
        return ([HttpResponseContext]@{ StatusCode = [HttpStatusCode]::BadRequest; Body = @{ Results = 'Select a single tenant' } })
    }

    try {
        $Agents = @(New-GraphGetRequest -uri 'https://graph.microsoft.com/v1.0/servicePrincipals/microsoft.graph.agentIdentity?$select=id,appId,displayName,accountEnabled,agentIdentityBlueprintId,createdByAppId,createdDateTime,disabledByMicrosoftStatus,tags&$top=100' -tenantid $TenantFilter -AsApp $true)

        $Results = if ($Agents.Count -gt 0) {
            # Blueprints and policies only add names; the list still works without them.
            $Blueprints = @{}
            try {
                foreach ($Blueprint in New-GraphGetRequest -uri 'https://graph.microsoft.com/v1.0/applications/microsoft.graph.agentIdentityBlueprint?$select=appId,displayName&$top=100' -tenantid $TenantFilter -AsApp $true) {
                    $Blueprints[[string]$Blueprint.appId] = $Blueprint.displayName
                }
            } catch { Write-Information "Could not read agent blueprints for $TenantFilter`: $($_.Exception.Message)" }
            $Policies = @{}
            try {
                foreach ($Policy in New-GraphGetRequest -uri 'https://graph.microsoft.com/v1.0/identityGovernance/lifecycleWorkflows/lifecyclePolicies' -tenantid $TenantFilter -AsApp $true) {
                    $Policies[[string]$Policy.id] = $Policy.displayName
                }
            } catch { Write-Information "Could not read lifecycle policies for $TenantFilter`: $($_.Exception.Message)" }

            $Requests = foreach ($Agent in $Agents) {
                @{ id = "sponsors|$($Agent.id)"; method = 'GET'; url = "servicePrincipals/$($Agent.id)/microsoft.graph.agentIdentity/sponsors?`$select=id,displayName,userPrincipalName" }
                @{ id = "owners|$($Agent.id)"; method = 'GET'; url = "servicePrincipals/$($Agent.id)/owners?`$select=id,displayName,userPrincipalName" }
                # The lifecycle path itself errors; only $expand works, one agent at a time.
                @{ id = "lifecycle|$($Agent.id)"; method = 'GET'; url = "servicePrincipals/$($Agent.id)/microsoft.graph.agentIdentity?`$select=id&`$expand=lifecycle" }
            }
            $Related = @{}
            foreach ($Response in New-GraphBulkRequest -tenantid $TenantFilter -Requests @($Requests) -Version 'v1.0' -asapp $true) {
                $Related[[string]$Response.id] = $Response
            }

            # Last sign-in by appId; missing from a collected report means no sign-in recorded.
            $SignIns = @{}
            $SignInsCollectedAt = $null
            $SignInRows = [System.Collections.Generic.List[object]]::new()
            foreach ($Item in @(Get-CIPPDbItem -TenantFilter $TenantFilter -Type 'ServicePrincipalSignInActivities')) {
                if ($Item.RowKey -eq 'ServicePrincipalSignInActivities-Count') { $SignInsCollectedAt = $Item.Timestamp } else { $SignInRows.Add($Item) }
            }
            if ($SignInRows.Count -gt 0) {
                if (-not $SignInsCollectedAt) { $SignInsCollectedAt = $SignInRows[0].Timestamp }
                foreach ($Row in New-CIPPDbRequest -TenantFilter $TenantFilter -Type 'ServicePrincipalSignInActivities' -Rows $SignInRows.ToArray() -Fields 'appId', 'lastSignInActivity') {
                    if ($Row.appId) { $SignIns[[string]$Row.appId] = $Row.lastSignInActivity.lastSignInDateTime }
                }
            }
            $MeasuredAt = if ($SignInsCollectedAt) { ([datetimeoffset]$SignInsCollectedAt).UtcDateTime }

            foreach ($Agent in $Agents) {
                $SponsorsResponse = $Related["sponsors|$($Agent.id)"]
                $Sponsors = @($SponsorsResponse.body.value)
                $Owners = @($Related["owners|$($Agent.id)"].body.value)
                $LifecycleResponse = $Related["lifecycle|$($Agent.id)"]
                $LifecycleRead = $LifecycleResponse.status -eq 200
                # A null lifecycle means no enabled policy governs the agent.
                $Lifecycle = $LifecycleResponse.body.lifecycle
                $Issues = @($Lifecycle.complianceIssues)
                $PolicyRef = $Lifecycle.effectiveGoverningPolicy
                $PolicyId = [string]($PolicyRef.id ?? $PolicyRef.policyId ?? $PolicyRef)
                $PolicyName = if ($PolicyId) { $Policies[$PolicyId] ?? $PolicyRef.displayName ?? $PolicyId }

                $LastSignIn = $SignIns[[string]$Agent.appId]
                $Since = if ($LastSignIn) { [datetime]$LastSignIn } elseif ($Agent.createdDateTime) { [datetime]$Agent.createdDateTime }
                $DaysInactive = if ($MeasuredAt -and $Since) { [math]::Max(0, [int][math]::Floor(($MeasuredAt - $Since.ToUniversalTime()).TotalDays)) }
                $Activity = if (-not $MeasuredAt) { 'No sign-in data' }
                elseif ($DaysInactive -ge $IdleDays) { "Idle $IdleDays+ days" }
                elseif (-not $LastSignIn) { 'No sign-in yet' }
                else { 'Active' }

                [PSCustomObject]@{
                    id                        = $Agent.id
                    appId                     = $Agent.appId
                    displayName               = $Agent.displayName
                    accountEnabled            = $Agent.accountEnabled
                    status                    = if ($Agent.accountEnabled) { 'Enabled' } else { 'Disabled' }
                    disabledByMicrosoftStatus = $Agent.disabledByMicrosoftStatus
                    blueprint                 = $Blueprints[[string]$Agent.agentIdentityBlueprintId] ?? $Agent.agentIdentityBlueprintId
                    agentIdentityBlueprintId  = $Agent.agentIdentityBlueprintId
                    createdByAppId            = $Agent.createdByAppId
                    createdDateTime           = $Agent.createdDateTime
                    sponsors                  = if ($SponsorsResponse.status -ne 200) { 'Unknown' } elseif ($Sponsors.Count -eq 0) { 'No sponsor' } else { ($Sponsors | ForEach-Object { $_.displayName ?? $_.userPrincipalName }) -join ', ' }
                    owners                    = ($Owners | ForEach-Object { $_.displayName ?? $_.userPrincipalName }) -join ', '
                    lastSignInDateTime        = $LastSignIn
                    daysInactive              = $DaysInactive
                    activity                  = $Activity
                    lastAttestationDateTime   = $Lifecycle.lastAttestationDateTime
                    attestation               = if (-not $LifecycleRead) { 'Unknown' } elseif (-not $Lifecycle) { 'Not governed' } elseif ($Lifecycle.lastAttestationDateTime) { 'Attested' } else { 'Never attested' }
                    complianceState           = if (-not $LifecycleRead) { 'Unknown' } elseif (-not $Lifecycle) { 'Not governed' } elseif ($Issues.Count -gt 0) { 'Non-compliant' } elseif ($PolicyId) { 'Compliant' } else { 'Not governed' }
                    complianceIssues          = ($Issues | ForEach-Object { $_.description ?? $_.issueCode }) -join '; '
                    governingPolicy           = $PolicyName
                    tags                      = $Agent.tags
                }
            }
        } else { @() }
        $Body = @{ Results = @($Results) }
        $StatusCode = [HttpStatusCode]::OK
    } catch {
        $ErrorMessage = Get-CippException -Exception $_
        Write-LogMessage -headers $Headers -API $APIName -tenant $TenantFilter -message "Failed to list agent identities: $($ErrorMessage.NormalizedError)" -Sev 'Error' -LogData $ErrorMessage
        $Body = @{ Results = "Failed to list agent identities: $($ErrorMessage.NormalizedError)" }
        $StatusCode = Get-CippErrorStatusCode -ErrorRecord $_
    }

    return ([HttpResponseContext]@{
            StatusCode = $StatusCode
            Body       = $Body
        })
}
