function Invoke-CIPPBaselineBlockUnrestrictedMultiTenantApps {
    <#
    .SYNOPSIS
        BlockUnrestrictedMultiTenantApps executor: turns on the multi-tenant audience restriction in the
        default app management policy.
    .DESCRIPTION
        Reads the live policy and writes applicationRestrictions back whole with only the audience
        restriction changed, so the credential restrictions beside it (AppManagementPolicy) survive
        whether Graph merges or replaces the complex value.
    .FUNCTIONALITY
        Internal
    #>
    [CmdletBinding()]
    param(
        $Remediate,
        $TenantFilter,
        $Current
    )

    $Uri = 'https://graph.microsoft.com/beta/policies/defaultAppManagementPolicy'
    $Policy = New-GraphGetRequest -tenantid $TenantFilter -uri $Uri -AsApp $true
    $Restrictions = [ordered]@{}
    foreach ($Property in @($Policy.applicationRestrictions.PSObject.Properties)) {
        if ($null -ne $Property.Value) { $Restrictions[$Property.Name] = $Property.Value }
    }
    $Audiences = [ordered]@{}
    foreach ($Property in @($Policy.applicationRestrictions.audiences.PSObject.Properties)) {
        if ($null -ne $Property.Value) { $Audiences[$Property.Name] = $Property.Value }
    }
    $Audiences['azureAdMultipleOrgs'] = @{ state = 'enabled' }
    $Restrictions['audiences'] = $Audiences

    $Body = ConvertTo-Json -Compress -Depth 20 -InputObject @{ isEnabled = $true; applicationRestrictions = $Restrictions }
    $null = New-GraphPostRequest -tenantid $TenantFilter -uri $Uri -type PATCH -body $Body -AsApp $true
    Write-LogMessage -API 'Baselines' -tenant $TenantFilter -message 'Enabled the default app management policy with the multi-tenant app audience restriction turned on.' -Sev 'Info'
}
