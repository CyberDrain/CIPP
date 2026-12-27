function Invoke-ListAgentBlueprints {
    <#
    .FUNCTIONALITY
        Entrypoint,TenantGroup
    .ROLE
        Tenant.AI.Read
    .DESCRIPTION
        Lists Entra agent identity blueprints with their agents, sponsors, credentials, permissions and last sign-in,
        including blueprints published by another tenant. AllTenants, or UseReportDB, reads the nightly cache.
    #>
    [CmdletBinding()]
    param($Request, $TriggerMetadata)
    $APIName = $Request.Params.CIPPEndpoint
    $Headers = $Request.Headers
    $TenantFilter = $Request.Query.tenantFilter
    # Serve from the reporting database instead of live Graph. Always on for AllTenants.
    $UseReportDB = $Request.Query.UseReportDB -eq $true -or $TenantFilter -eq 'AllTenants'

    if (-not $TenantFilter) {
        return ([HttpResponseContext]@{ StatusCode = [HttpStatusCode]::BadRequest; Body = @{ Results = 'tenantFilter is required' } })
    }

    try {
        $ByTenant = [ordered]@{}
        if ($UseReportDB) {
            $Cached = Get-CIPPDbItem -TenantFilter $TenantFilter -Type 'AgentBlueprints' -ByTenant
            foreach ($Tenant in $Cached.PSBase.Keys) {
                $ByTenant[$Tenant] = @(foreach ($Row in $Cached[$Tenant]) {
                        if ($Row.RowKey -eq 'AgentBlueprints-Count') { continue }
                        $Blueprint = try { [CIPP.CippJson]::ConvertFromJson($Row.Data, $null) } catch { continue }
                        $Blueprint.PSObject.Properties.Add([psnoteproperty]::new('CacheTimestamp', $Row.Timestamp))
                        $Blueprint
                    })
            }
            if ($TenantFilter -ne 'AllTenants' -and $ByTenant.PSBase.Count -eq 0 -and @(Get-CIPPDbItem -TenantFilter $TenantFilter -Type 'AgentBlueprints' -CountsOnly).Count -eq 0) {
                throw [System.Management.Automation.ItemNotFoundException]::new("No agent blueprint data is cached for $TenantFilter yet. Sync the report data first.")
            }
        } else {
            $ByTenant[$TenantFilter] = @(Get-CIPPAgentBlueprint -TenantFilter $TenantFilter)
        }

        $Now = [datetime]::UtcNow
        $Body = @(foreach ($Tenant in $ByTenant.PSBase.Keys) {
                if ($ByTenant[$Tenant].Count -eq 0) { continue }
                $SignIns = @{}
                foreach ($Row in New-CIPPDbRequest -TenantFilter $Tenant -Type 'ServicePrincipalSignInActivities' -Fields 'appId', 'lastSignInActivity') {
                    if ($Row.appId -and $Row.lastSignInActivity.lastSignInDateTime) { $SignIns[[string]$Row.appId] = ([datetime]$Row.lastSignInActivity.lastSignInDateTime).ToUniversalTime() }
                }

                foreach ($Blueprint in $ByTenant[$Tenant]) {
                    # The blueprint's own sign-ins or any of its agents'.
                    $LastSignIn = $SignIns[[string]$Blueprint.appId]
                    foreach ($Agent in $Blueprint.agents) {
                        $Seen = $SignIns[[string]$Agent.appId]
                        if ($Seen -and (-not $LastSignIn -or $Seen -gt $LastSignIn)) { $LastSignIn = $Seen }
                    }

                    $NextExpiry = $null
                    $Expired = 0
                    $Credentials = @($Blueprint.passwordCredentials; $Blueprint.keyCredentials).Where({ $_ })
                    foreach ($Credential in $Credentials) {
                        if (-not $Credential.endDateTime) { continue }
                        $End = ([datetime]$Credential.endDateTime).ToUniversalTime()
                        if ($End -le $Now) { $Expired++ } elseif (-not $NextExpiry -or $End -lt $NextExpiry) { $NextExpiry = $End }
                    }
                    $CredentialStatus = if ($Expired -gt 0) { 'Expired' }
                    elseif ($NextExpiry -and $NextExpiry -lt $Now.AddDays(30)) { 'Expires within 30 days' }
                    elseif ($Credentials.Count -gt 0) { 'Valid' }
                    elseif (@($Blueprint.federatedCredentials).Count -gt 0) { 'Federated only' }
                    elseif ($Blueprint.registeredHere) { 'None' }
                    else { 'Managed by publisher' }

                    [PSCustomObject]@{
                        Tenant                    = $Tenant
                        appId                     = $Blueprint.appId
                        principalId               = $Blueprint.principalId
                        displayName               = $Blueprint.displayName
                        description               = $Blueprint.description
                        status                    = if (-not $Blueprint.principalId) { 'Not in use' } elseif ($Blueprint.disabledByMicrosoftStatus) { 'Disabled by Microsoft' } elseif ($Blueprint.accountEnabled) { 'Enabled' } else { 'Disabled' }
                        accountEnabled            = $Blueprint.accountEnabled
                        registeredHere            = $Blueprint.registeredHere
                        publishedBy               = if ($Blueprint.registeredHere) { 'This tenant' } else { $Blueprint.publisherName ?? $Blueprint.appOwnerOrganizationId ?? 'Another tenant' }
                        agentCount                = @($Blueprint.agents).Count
                        agents                    = @($Blueprint.agents)
                        sponsors                  = if (@($Blueprint.sponsors).Count -eq 0) { 'No sponsor' } else { @(foreach ($Item in $Blueprint.sponsors) { $Item.displayName ?? $Item.userPrincipalName ?? $Item.id }) -join ', ' }
                        # Names a template can carry: a sponsor's UPN, or a group's name.
                        sponsorNames              = @(foreach ($Item in $Blueprint.sponsors) { $Item.userPrincipalName ?? $Item.displayName })
                        owners                    = @(foreach ($Item in $Blueprint.owners) { $Item.displayName ?? $Item.userPrincipalName ?? $Item.id }) -join ', '
                        credentialStatus          = $CredentialStatus
                        credentialEndDateTime     = $NextExpiry
                        passwordCredentials       = @($Blueprint.passwordCredentials)
                        keyCredentials            = @($Blueprint.keyCredentials)
                        federatedCredentials      = @($Blueprint.federatedCredentials)
                        permissionRisk            = if (@($Blueprint.permissions).Where({ $_.impact -in 'High', 'Critical' }).Count -gt 0) { 'High impact' } elseif (@($Blueprint.permissions).Count -gt 0) { 'Standard' } else { 'No permissions' }
                        permissions               = @($Blueprint.permissions)
                        inheritablePermissions    = @($Blueprint.inheritablePermissions)
                        lastSignInDateTime        = $LastSignIn
                        createdDateTime           = $Blueprint.createdDateTime
                        CacheTimestamp            = $Blueprint.CacheTimestamp
                    }
                }
            })
        $StatusCode = [HttpStatusCode]::OK
    } catch {
        $ErrorMessage = Get-CippException -Exception $_
        $StatusCode = Get-CippErrorStatusCode -ErrorRecord $_
        $Body = @{ Results = "Failed to list agent blueprints: $($ErrorMessage.NormalizedError)" }
        Write-LogMessage -headers $Headers -API $APIName -tenant $TenantFilter -message $Body.Results -Sev ([int]$StatusCode -ge 500 ? 'Error' : 'Warning') -LogData $ErrorMessage
    }

    return ([HttpResponseContext]@{
            StatusCode = $StatusCode
            Body       = $Body
        })
}
