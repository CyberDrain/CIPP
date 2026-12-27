function Get-CIPPBaselineOauthConsentState {
    <#
    .SYNOPSIS
        Prepare hook for OauthConsent: is user consent routed through the CIPP consent
        policy with the allowed apps (and optionally low-risk apps) included.
    .DESCRIPTION
        Graded facts: the default user role's only user consent policy is
        ManagePermissionGrantsForSelf.cipp-consent-policy, and every expected include exists
        on that policy - the fixed Office 365 Management delegated include plus, per allowed
        app, a delegated and an application include. With AllowLowRisk, the policy also
        includes Microsoft's two low-risk condition sets (verified publishers, and apps
        registered in the tenant itself) and Microsoft Graph's low permission classifications
        exist, without which a low include matches nothing. Extra includes an operator added
        are not graded; the remediation only ever adds, so grading extras would be permanent
        unfixable drift.

        The includes and classifications are read LIVE: neither is cached. A read failure on
        a tenant that has never had the policy created reads as no includes, which is the
        honest state.
    .FUNCTIONALITY
        Internal
    #>
    [CmdletBinding()]
    param(
        $Item,
        $TenantFilter
    )

    $AuthPolicy = @(Get-CIPPBaselineCacheRows -TenantFilter $TenantFilter -Type 'AuthorizationPolicy')[0]
    if (-not $AuthPolicy) { return @{ Current = $null } }

    $AllowedApps = @("$($Item.Variables.AllowedApps)" -split ',' | ForEach-Object { $_.Trim() } | Where-Object { $_ } | Sort-Object -Unique)
    $AllowLowRisk = $Item.Variables.AllowLowRisk -eq $true

    $Includes = @(try {
            New-GraphGetRequest -uri 'https://graph.microsoft.com/beta/policies/permissionGrantPolicies/cipp-consent-policy/includes' -tenantid $TenantFilter -ErrorAction Stop
        } catch { @() })

    $ExpectedIncludes = [System.Collections.Generic.List[string]]::new()
    $ExpectedIncludes.Add('delegated|00b41c95-dab0-4487-9791-b9d2c32c80f2')
    foreach ($App in $AllowedApps) {
        $ExpectedIncludes.Add("delegated|$App")
        $ExpectedIncludes.Add("application|$App")
    }
    $TenantId = $null
    if ($AllowLowRisk) {
        $ExpectedIncludes.Add('delegated|low|verified')
        $ExpectedIncludes.Add('delegated|low|own')
        $TenantId = "$((Get-Tenants -TenantFilter $TenantFilter).customerId)"
    }

    $Present = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::OrdinalIgnoreCase)
    foreach ($Include in $Includes) {
        $Type = "$($Include.permissionType)".ToLowerInvariant()
        $AppIds = @($Include.clientApplicationIds)
        foreach ($AppId in $AppIds) { [void]$Present.Add("$Type|$AppId") }
        if ($Type -eq 'delegated' -and "$($Include.permissionClassification)" -eq 'low' -and $AppIds -contains 'all') {
            if ($Include.clientApplicationsFromVerifiedPublisherOnly -eq $true) { [void]$Present.Add('delegated|low|verified') }
            if ($TenantId -and @($Include.clientApplicationTenantIds) -contains $TenantId) { [void]$Present.Add('delegated|low|own') }
        }
    }
    $Missing = @(foreach ($Key in $ExpectedIncludes) { if (-not $Present.Contains($Key)) { $Key } })

    $AssignedPolicies = @($AuthPolicy.permissionGrantPolicyIdsAssignedToDefaultUserRole)
    $SelfPolicies = @($AssignedPolicies -like 'ManagePermissionGrantsForSelf.*')
    $Current = [PSCustomObject]@{
        consentPolicyAssigned = ($SelfPolicies -join ',') -eq 'ManagePermissionGrantsForSelf.cipp-consent-policy'
        missingIncludes       = @($Missing | Sort-Object)
    }
    $Expected = [PSCustomObject]@{ consentPolicyAssigned = $true; missingIncludes = @() }

    if ($AllowLowRisk) {
        $Classified = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::OrdinalIgnoreCase)
        try {
            foreach ($Row in @(New-GraphGetRequest -uri "https://graph.microsoft.com/beta/servicePrincipals(appId='00000003-0000-0000-c000-000000000000')/delegatedPermissionClassifications" -tenantid $TenantFilter -ErrorAction Stop)) {
                if ("$($Row.classification)" -eq 'low') { [void]$Classified.Add("$($Row.permissionName)") }
            }
        } catch {
            Write-Information "Baselines: permission classification read on $TenantFilter failed: $($_.Exception.Message)"
        }
        $Current.PSObject.Properties.Add([psnoteproperty]::new('missingClassifications', @(foreach ($Name in @('email', 'offline_access', 'openid', 'profile', 'User.Read')) { if (-not $Classified.Contains($Name)) { $Name } })))
        $Expected.PSObject.Properties.Add([psnoteproperty]::new('missingClassifications', @()))
    }

    # Carried for the executor, never graded.
    $Current.PSObject.Properties.Add([psnoteproperty]::new('policyExists', [bool]($Includes.Count -gt 0)))
    $Current.PSObject.Properties.Add([psnoteproperty]::new('tenantId', $TenantId))
    $Current.PSObject.Properties.Add([psnoteproperty]::new('otherAssignedPolicies', @($AssignedPolicies -notlike 'ManagePermissionGrantsForSelf.*')))

    @{
        Expected = $Expected
        Current  = $Current
    }
}
