function Get-CIPPBaselineWindows365ProvisioningPolicyState {
    <#
    .SYNOPSIS
        Prepare hook for Windows365ProvisioningPolicy: one named Windows 365 provisioning policy.
    .DESCRIPTION
        Finds the policy by name in the Windows 365 provisioning policies cache and grades the image, single
        sign-on and the geography. The Windows language, description, naming template and groups grade only when the
        baseline sets them. A hybrid joined policy, or one on an Azure network connection, is not graded: changing it
        to Microsoft Entra join would drop its network connection.
    .FUNCTIONALITY
        Internal
    #>
    [CmdletBinding()]
    param(
        $Item,
        $TenantFilter
    )

    $Policies = @(Get-CIPPBaselineCacheRows -TenantFilter $TenantFilter -Type 'Windows365ProvisioningPolicies')
    if ($Policies.Count -eq 0 -and -not (Test-CIPPBaselineCacheCollected -TenantFilter $TenantFilter -Type 'Windows365ProvisioningPolicies')) {
        return @{ Current = $null }
    }

    $V = $Item.Variables
    $DisplayName = "$($V.DisplayName.value ?? $V.DisplayName)"
    $ImageId = "$($V.ImageId.value ?? $V.ImageId)"
    $Geography = "$($V.Geography.value ?? $V.Geography)"
    if ([string]::IsNullOrWhiteSpace($DisplayName) -or [string]::IsNullOrWhiteSpace($ImageId) -or [string]::IsNullOrWhiteSpace($Geography)) {
        return @{ Current = $null; ConfigError = $true }
    }
    $Object = $null
    foreach ($Row in $Policies) { if ("$($Row.displayName)" -eq $DisplayName) { $Object = $Row; break } }
    $Join = @($Object.domainJoinConfigurations)[0]
    if ($Object -and ($Join.onPremisesConnectionId -or "$($Join.domainJoinType ?? $Join.type)" -eq 'hybridAzureADJoin')) {
        return @{ Current = $null; NoDataReason = "'$DisplayName' uses hybrid join or an Azure network connection, which this baseline does not manage. Use another policy name."; ConfigError = $true }
    }

    $Expected = [ordered]@{
        policyExists       = $true
        imageId            = $ImageId
        enableSingleSignOn = $V.EnableSingleSignOn -eq $true
        geography          = $Geography
    }
    if ($V.Locale) { $Expected.locale = "$($V.Locale)" }
    $Current = [ordered]@{
        policyExists       = $null -ne $Object
        imageId            = "$($Object.imageId)"
        enableSingleSignOn = $Object.enableSingleSignOn -eq $true
        geography          = "$($Join.geographicLocationType)"
        locale             = "$($Object.windowsSetting.locale)"
    }
    if ($V.Description) {
        $Expected.description = "$($V.Description)"
        $Current.description = "$($Object.description)"
    }
    if ($V.NamingTemplate) {
        $Expected.namingTemplate = "$($V.NamingTemplate)"
        $Current.namingTemplate = "$($Object.cloudPcNamingTemplate)"
    }

    $Groups = if ($V.Groups) { Get-CIPPBaselineAssignmentGroupState -TenantFilter $TenantFilter -Groups $V.Groups -AssignedGroupIds @($Object.assignments.target.groupId) }
    if ($Groups.NoDataReason) { return @{ Current = $null; NoDataReason = $Groups.NoDataReason; ConfigError = $Groups.ConfigError } }
    if ($Groups) {
        $Expected.groups = $Groups.Expected
        $Current.groups = $Groups.Current
    }

    $Current = [PSCustomObject]$Current
    $Current | Add-Member -NotePropertyName 'groupIds' -NotePropertyValue $Groups.GroupIds
    @{ Expected = [PSCustomObject]$Expected; Current = $Current }
}
