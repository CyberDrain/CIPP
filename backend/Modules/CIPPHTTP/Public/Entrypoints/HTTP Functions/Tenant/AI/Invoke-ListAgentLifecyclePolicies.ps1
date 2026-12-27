function Invoke-ListAgentLifecyclePolicies {
    <#
    .FUNCTIONALITY
        Entrypoint
    .ROLE
        Tenant.AI.Read
    .DESCRIPTION
        Lists the tenant's agent identity lifecycle policies (Entra ID Governance) with their rules, grace period,
        enforcement action and whether each is Microsoft's system default.
    #>
    [CmdletBinding()]
    param($Request, $TriggerMetadata)
    $APIName = $Request.Params.CIPPEndpoint
    $Headers = $Request.Headers
    $TenantFilter = $Request.Query.tenantFilter ?? $Request.Body.tenantFilter

    if (-not $TenantFilter -or $TenantFilter -eq 'AllTenants') {
        return ([HttpResponseContext]@{ StatusCode = [HttpStatusCode]::BadRequest; Body = @{ Results = 'Select a single tenant' } })
    }

    try {
        $Policies = @(New-GraphGetRequest -uri 'https://graph.microsoft.com/v1.0/identityGovernance/lifecycleWorkflows/lifecyclePolicies?$select=id,displayName,isEnabled,policySource,gracePeriodInDays,enforcementAction,notificationSchedule&$expand=rules' -tenantid $TenantFilter -AsApp $true).Where({ $_.'@odata.type' -match 'agentIdentityLifecyclePolicy' })
        $Results = foreach ($Policy in $Policies) {
            $Rules = foreach ($Rule in @($Policy.rules)) {
                $Type = "$($Rule.'@odata.type')" -replace '^#microsoft\.graph\.identityGovernance\.', ''
                $Detail = switch ($Type) {
                    'inactivityRule' { "inactive $($Rule.lastActivityThresholdInDays) days" }
                    'periodicAttestationRule' { "attest every $($Rule.attestationIntervalInDays) days" }
                    'sponsorPresenceRule' { 'sponsor required' }
                    default { $Type }
                }
                if ($Rule.gracePeriodInDays) { $Detail += ", $($Rule.gracePeriodInDays) day grace" }
                if ($Rule.isEnabled -eq $false) { $Detail += ' (off)' }
                $Detail
            }
            $Action = $Policy.enforcementAction
            $ActionType = "$($Action.'@odata.type')" -replace '^#microsoft\.graph\.identityGovernance\.', ''
            [PSCustomObject]@{
                id                = $Policy.id
                displayName       = $Policy.displayName
                isEnabled         = $Policy.isEnabled
                isSystemDefault   = $Policy.policySource -eq 'systemDefault'
                rules             = @($Rules)
                gracePeriodInDays = $Policy.gracePeriodInDays
                enforcementAction = switch ($ActionType) {
                    'disableOnlyEnforcementAction' { 'Disable' }
                    'deleteOnlyEnforcementAction' { 'Delete' }
                    'disableThenDeleteEnforcementAction' { "Disable, then delete after $($Action.deletionGracePeriodInDays) days" }
                    default { $ActionType }
                }
                notifyAfterDays   = @(@($Policy.notificationSchedule.offsetsAfterNonComplianceInDays).Where({ $null -ne $_ }))
            }
        }
        $Body = @{ Results = @($Results) }
        $StatusCode = [HttpStatusCode]::OK
    } catch {
        $ErrorMessage = Get-CippException -Exception $_
        Write-LogMessage -headers $Headers -API $APIName -tenant $TenantFilter -message "Failed to list agent lifecycle policies: $($ErrorMessage.NormalizedError)" -Sev 'Error' -LogData $ErrorMessage
        $Body = @{ Results = "Failed to list agent lifecycle policies: $($ErrorMessage.NormalizedError)" }
        $StatusCode = Get-CippErrorStatusCode -ErrorRecord $_
    }

    return ([HttpResponseContext]@{
            StatusCode = $StatusCode
            Body       = $Body
        })
}
