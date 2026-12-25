function Invoke-CIPPBaselineWindows365ProvisioningPolicy {
    <#
    .SYNOPSIS
        Windows365ProvisioningPolicy executor: creates or updates the named Windows 365 provisioning policy and assigns it.
    .DESCRIPTION
        Reads the policies live, so a policy created earlier in the same run is updated rather than duplicated.
        Cloud PCs are Microsoft Entra joined in the chosen geography, where Windows 365 picks the region. An
        update sends the join settings only when the geography differs.
    .FUNCTIONALITY
        Internal
    #>
    [CmdletBinding()]
    param(
        $Remediate,
        $TenantFilter,
        $Current
    )

    $Base = 'https://graph.microsoft.com/beta/deviceManagement/virtualEndpoint/provisioningPolicies'
    # Newer geographies (mexico, australiaNewZealand) are evolvable enum members
    $Prefer = @{ Prefer = 'include-unknown-enum-members' }
    $DisplayName = "$($Remediate.displayName.value ?? $Remediate.displayName)"
    $Geography = "$($Remediate.geography.value ?? $Remediate.geography)"
    $Policy = @{
        imageId            = "$($Remediate.imageId.value ?? $Remediate.imageId)"
        imageType          = 'gallery'
        enableSingleSignOn = $Remediate.enableSingleSignOn -eq $true
    }
    if ($Remediate.locale) { $Policy.windowsSetting = @{ locale = "$($Remediate.locale)" } }
    if ($Remediate.description) { $Policy.description = "$($Remediate.description)" }
    if ($Remediate.namingTemplate) { $Policy.cloudPcNamingTemplate = "$($Remediate.namingTemplate)" }
    $JoinConfiguration = @(@{ domainJoinType = 'azureADJoin'; regionName = 'automatic'; regionGroup = 'automatic'; geographicLocationType = $Geography })

    $Id = $null
    foreach ($Existing in @(New-GraphGetRequest -uri $Base -tenantid $TenantFilter)) { if ("$($Existing.displayName)" -eq $DisplayName) { $Id = $Existing.id; break } }
    if ($Id) {
        if ($Current.geography -ne $Geography) { $Policy.domainJoinConfigurations = $JoinConfiguration }
        $null = New-GraphPOSTRequest -uri "$Base/$Id" -tenantid $TenantFilter -type PATCH -body (ConvertTo-Json -Depth 6 -Compress -InputObject $Policy) -AddedHeaders $Prefer
    } else {
        $Policy.displayName = $DisplayName
        $Policy.provisioningType = 'dedicated'
        $Policy.domainJoinConfigurations = $JoinConfiguration
        $Id = (New-GraphPOSTRequest -uri $Base -tenantid $TenantFilter -type POST -body (ConvertTo-Json -Depth 6 -Compress -InputObject $Policy) -AddedHeaders $Prefer).id
        if (-not $Id) { throw "Windows 365 did not return the new provisioning policy '$DisplayName'." }
    }

    # Assigning replaces every existing assignment, so it always sends the full list
    if ($null -ne $Current.groupIds) {
        $Assignments = @(foreach ($GroupId in @($Current.groupIds)) {
                @{ target = @{ '@odata.type' = 'microsoft.graph.cloudPcManagementGroupAssignmentTarget'; groupId = "$GroupId" } }
            })
        $null = New-GraphPOSTRequest -uri "$Base/$Id/assign" -tenantid $TenantFilter -type POST -body (ConvertTo-Json -Depth 6 -Compress -InputObject @{ assignments = $Assignments })
    }
}
