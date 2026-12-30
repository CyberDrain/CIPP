function Test-CIPPGDAPRelationships {
    <#
    .FUNCTIONALITY
        Internal
    #>
    [CmdletBinding()]
    param (
        $TenantFilter,
        $APIName = 'Access Check',
        $Headers,
        [string]$PartnerTenantId
    )

    if (!$PartnerTenantId) { $PartnerTenantId = $env:TenantID }
    $IsPrimaryPartner = $PartnerTenantId -eq $env:TenantID
    $PartnerLabel = if ($IsPrimaryPartner) { '*Partner Tenant' } else { "*Partner Tenant ($((Get-CIPPPartnerTenant -PartnerTenantId $PartnerTenantId).displayName ?? $PartnerTenantId))" }

    $GDAPissues = [System.Collections.Generic.List[object]]@()
    $MissingGroups = [System.Collections.Generic.List[object]]@()
    $RoleMappingResults = [System.Collections.Generic.List[object]]@()
    try {
        #Get graph request to list all relationships.
        $Relationships = New-GraphGetRequest -uri "https://graph.microsoft.com/beta/tenantRelationships/delegatedAdminRelationships?`$filter=status eq 'active'" -tenantid $PartnerTenantId -NoAuthCheck $true
        #Group relationships by tenant. The tenant information is in $relationships.customer.TenantId.
        $RelationshipsByTenant = $Relationships | Group-Object -Property { $_.customer.TenantId }
        foreach ($Tenant in $RelationshipsByTenant) {
            if ($Tenant.Group.displayName.count -le 1 -and $Tenant.Group.displayName -like 'MLT_*') {
                $GDAPissues.add([PSCustomObject]@{
                        Type         = 'Error'
                        Issue        = 'This tenant only has a MLT(Microsoft Led Transition) relationship. This is a read-only relationship. You must migrate this tenant to GDAP.'
                        Tenant       = [string]$Tenant.Group.customer.displayName
                        Relationship = [string]$Tenant.Group.displayName
                        Link         = 'https://docs.cipp.app/setup/installation/gdap-invite-wizard'
                    }) | Out-Null
            }
            foreach ($Group in $Tenant.Group) {
                if ('62e90394-69f5-4237-9190-012177145e10' -in $Group.accessDetails.unifiedRoles.roleDefinitionId) {
                    $GDAPissues.add([PSCustomObject]@{
                            Type         = 'Warning'
                            Issue        = 'The relationship has global administrator access. Auto-Extend is not available.'
                            Tenant       = [string]$Group.customer.displayName
                            Relationship = [string]$Group.displayName
                            Link         = 'https://docs.cipp.app/setup/maintaining-cipp/recommended-roles'

                        }) | Out-Null
                }
            }

        }
        $me = (New-GraphGetRequest -uri 'https://graph.microsoft.com/beta/me?$select=UserPrincipalName' -tenantid $PartnerTenantId -NoAuthCheck $true).UserPrincipalName
        $DefaultGroups = New-GraphGetRequest -uri "https://graph.microsoft.com/beta/groups?`$filter=startsWith(displayName,'M365 GDAP')&`$select=id,displayName&`$top=999" -tenantid $PartnerTenantId -NoAuthCheck $true
        $SAMUserMemberships = @(New-GraphGetRequest -uri 'https://graph.microsoft.com/beta/me/memberOf?$select=id,displayName,isAssignableToRole' -tenantid $PartnerTenantId -NoAuthCheck $true)
        $RecommendedRoles = @(
            @{ Name = 'Application Administrator'; Id = '9b895d92-2cd3-44c7-9d02-a6ac2d5ea5c3' },
            @{ Name = 'User Administrator'; Id = 'fe930be7-5e62-47db-91af-98c3a49a38b1' },
            @{ Name = 'Intune Administrator'; Id = '3a2c62db-5318-420d-8d74-23affee5d9d5' },
            @{ Name = 'Exchange Administrator'; Id = '29232cdf-9323-42fd-ade2-1d097af3e4de' },
            @{ Name = 'Security Administrator'; Id = '194ae4cb-b126-40b2-bd5b-6091b380977d' },
            @{ Name = 'Cloud App Security Administrator'; Id = '892c5842-a9a6-463a-8041-72aa08ca3cf6' },
            @{ Name = 'Cloud Device Administrator'; Id = '7698a772-787b-4ac8-901f-60d6b08affd2' },
            @{ Name = 'Teams Administrator'; Id = '69091246-20e8-4a56-aa4d-066075b2a7a8' },
            @{ Name = 'SharePoint Administrator'; Id = 'f28a1f50-f6e7-4571-818b-6a12f2af6b6c' },
            @{ Name = 'Authentication Policy Administrator'; Id = '0526716b-113d-4c15-b2c8-68e3c22b9f80' },
            @{ Name = 'Privileged Role Administrator'; Id = 'e8611ab8-c189-46e8-94e1-60213ab1f814' },
            @{ Name = 'Privileged Authentication Administrator'; Id = '7be44c8a-adaf-4e2a-84d6-ab2649e08a13' },
            @{ Name = 'Billing Administrator'; Id = 'b0f54661-2d74-4c50-afa3-1ec803f12efe' },
            @{ Name = 'Global Reader'; Id = 'f2ef992c-3afb-46b9-b7cf-a126ee74c451' },
            @{ Name = 'Domain Name Administrator'; Id = '8329153b-31d0-4727-b945-745eb3bc5f31' }
        )
        $RolesTable = Get-CIPPTable -TableName 'GDAPRoles'
        $StoredRoleMappings = Get-CIPPAzDataTableEntity @RolesTable -Filter "PartitionKey eq 'Roles'"
        $RoleAssignableGroups = $SAMUserMemberships | Where-Object { $_.isAssignableToRole }
        $NestedGroups = [System.Collections.Generic.List[object]]::new()
        foreach ($RoleGroup in $RoleAssignableGroups) {
            Write-Information "Getting nested group memberships for $($RoleGroup.displayName)"
            $NestedGroups.AddRange(@(New-GraphGetRequest -uri "https://graph.microsoft.com/beta/groups/$($RoleGroup.id)/memberOf?`$select=id,displayName" -tenantid $PartnerTenantId -NoAuthCheck $true))
        }
        $Memberships = $SAMUserMemberships + $NestedGroups
        if (-not ($Memberships.displayName -match 'AdminAgents')) {
            $GDAPissues.add([PSCustomObject]@{
                    Type         = 'Error'
                    Issue        = "AdminAgents is not assigned to the SAM user $me. If you have migrated outside of CIPP this is to be expected. Please perform an access check to make sure you have the correct set of permissions."
                    Tenant       = $PartnerLabel
                    Relationship = 'None'
                    Link         = 'https://docs.cipp.app/setup/maintaining-cipp/recommended-roles'
                }) | Out-Null
            $MissingGroups.Add([PSCustomObject]@{
                    Name = 'AdminAgents'
                    Type = 'SAM User Membership'
                }) | Out-Null
        }

        # Rows without a partner tenant predate multi-partner and belong to the primary
        $PartnerRoleMappings = @($StoredRoleMappings).Where({ $_ -and ($_.partnerTenantId ? $_.partnerTenantId : $env:TenantID) -eq $PartnerTenantId })
        $CIPPGroupCount = 0
        foreach ($Role in $RecommendedRoles) {
            $GroupName = "M365 GDAP $($Role.Name)"
            $MappedGroups = $PartnerRoleMappings.Where({ $_.roleDefinitionId -eq $Role.Id })
            if ($MappedGroups.Count -gt 0) {
                $GroupName = $MappedGroups.GroupName -join ' or '
                $GroupExists = $true
                $IsMember = @($MappedGroups.GroupId).Where({ $_ -in $Memberships.id }).Count -gt 0
            } else {
                $GroupExists = [bool](@($DefaultGroups.displayName) -match $GroupName)
                $IsMember = [bool](@($Memberships.displayName) -match $GroupName)
            }
            if ($GroupExists) { $CIPPGroupCount++ }
            if (-not $IsMember) {
                $GDAPissues.add([PSCustomObject]@{
                        Type         = 'Warning'
                        Issue        = "$GroupName is not assigned to the SAM user $me, which needs it for the $($Role.Name) role. If you have migrated outside of CIPP this is to be expected. Please perform an access check to make sure you have the correct set of permissions."
                        Tenant       = $PartnerLabel
                        Relationship = 'None'
                        Link         = 'https://docs.cipp.app/setup/maintaining-cipp/recommended-roles'
                    }) | Out-Null
                $MissingGroups.Add([PSCustomObject]@{
                        Name = $GroupName
                        Type = 'SAM User Membership'
                    }) | Out-Null
            }
        }
        if ($CIPPGroupCount -lt 15) {
            $GDAPissues.add([PSCustomObject]@{
                    Type         = 'Warning'
                    Issue        = "We only found $($CIPPGroupCount) of the 15 required groups. If you have migrated outside of CIPP this is to be expected. Please perform an access check to make sure you have the correct set of permissions."
                    Tenant       = $PartnerLabel
                    Relationship = 'None'
                    Link         = 'https://docs.cipp.app/setup/maintaining-cipp/recommended-roles'

                }) | Out-Null
        }

        # GDAP invites/onboarding call the Partner Center API with delegated auth, so obtain a token for that
        # audience and confirm the user_impersonation scope is in it, the same way the access permissions check
        # inspects the Graph token. The token request itself fails with AADSTS65001 when the scope was never
        # consented for the SAM app in the partner tenant.
        try {
            $PartnerCenterToken = Get-GraphToken -tenantid $PartnerTenantId -scope 'https://api.partnercenter.microsoft.com/.default' -returnRefresh $true -SkipCache $true
            $PartnerCenterTokenDetails = Read-JwtAccessDetails -Token $PartnerCenterToken.access_token
            if ($PartnerCenterTokenDetails.Scope -notcontains 'user_impersonation') {
                $GDAPissues.add([PSCustomObject]@{
                        Type         = 'Error'
                        Issue        = "The Partner Center API token for the SAM application does not contain the 'user_impersonation' scope. This permission is part of the CIPP defaults, so this usually indicates a wider problem with the SAM application's permissions. Run the Permissions check and repair permissions, then refresh this check. GDAP invites and tenant onboarding will fail until this is resolved."
                        Tenant       = $PartnerLabel
                        Relationship = 'None'
                        Link         = 'https://docs.cipp.app/setup/installation/permissions'
                    }) | Out-Null
            }
        } catch {
            $ErrorMessage = Get-CippException -Exception $_
            # The Partner Center consent is part of the CIPP defaults, so a missing grant rarely happens in
            # isolation - a failure here usually points at a wider SAM application or token problem.
            if ($ErrorMessage.NormalizedError -match 'AADSTS65001|consent') {
                $Issue = "The Partner Center API 'user_impersonation' delegated permission is not consented for the SAM application. This permission is part of the CIPP defaults, so this usually indicates a wider problem with the SAM application's permissions. Run the Permissions check and repair permissions, then refresh this check. GDAP invites and tenant onboarding will fail until this is resolved."
            } else {
                $Issue = "Could not obtain a Partner Center API token: $($ErrorMessage.NormalizedError). This usually indicates a problem with the SAM application or its tokens rather than the Partner Center permission itself - run the Permissions check for details. GDAP invites and tenant onboarding will fail until this is resolved."
            }
            $GDAPissues.add([PSCustomObject]@{
                    Type         = 'Error'
                    Issue        = $Issue
                    Tenant       = $PartnerLabel
                    Relationship = 'None'
                    Link         = 'https://docs.cipp.app/setup/installation/permissions'
                }) | Out-Null
        }

        # Validate that every stored GDAP role mapping still points at a group that exists in the partner tenant.
        # A drifted/deleted GroupId is what causes the "access container does not exist" error during onboarding.
        # Problems are added to GDAPIssues as errors (so they count toward the Errors total) and tagged with
        # Category 'RoleMapping' so the frontend can keep them out of the GDAP Issues table (the detail/repair view
        # lives in RoleMappingResults).
        if ($IsPrimaryPartner -and ($StoredRoleMappings | Measure-Object).Count -gt 0) {
            # Read-only check: do not write back or recreate groups from the access check card
            $MappingCheck = Test-CIPPGDAPGroupMappings -RoleMappings $StoredRoleMappings -Headers $Headers
            $RoleMappingResults.AddRange(@($MappingCheck.Results))
            foreach ($MappingResult in $MappingCheck.Results) {
                if ($MappingResult.Status -eq 'Missing') {
                    $GDAPissues.add([PSCustomObject]@{
                            Type         = 'Error'
                            Category     = 'RoleMapping'
                            Issue        = "The GDAP role mapping for '$($MappingResult.GroupName)' references a security group that no longer exists in the partner tenant. Onboarding group mapping will fail until the GDAP roles are recreated."
                            Tenant       = $PartnerLabel
                            Relationship = 'None'
                            Link         = 'https://docs.cipp.app/setup/maintaining-cipp/recommended-roles'
                        }) | Out-Null
                } elseif ($MappingResult.Status -eq 'Stale') {
                    $GDAPissues.add([PSCustomObject]@{
                            Type         = 'Error'
                            Category     = 'RoleMapping'
                            Issue        = "The GDAP role mapping for '$($MappingResult.GroupName)' points at a stale group id but a matching group still exists. Use 'Repair Role Mappings' under Details to correct the stored group id."
                            Tenant       = $PartnerLabel
                            Relationship = 'None'
                            Link         = 'https://docs.cipp.app/setup/maintaining-cipp/recommended-roles'
                        }) | Out-Null
                }
            }
        }

    } catch {
        $ErrorMessage = Get-CippException -Exception $_
        Write-LogMessage -headers $Headers -API $APINAME -message "Failed to run GDAP check for $($TenantFilter): $($ErrorMessage.NormalizedError)" -Sev 'Error' -LogData $ErrorMessage
        # An aborted run must not read as a pass
        $GDAPissues.add([PSCustomObject]@{
                Type         = 'Error'
                Issue        = "The GDAP check could not run for this partner tenant: $($ErrorMessage.NormalizedError)."
                Tenant       = $PartnerLabel
                Relationship = 'None'
                Link         = 'https://docs.cipp.app/setup/installation/permissions'
            }) | Out-Null
    }

    $GDAPRelationships = [PSCustomObject]@{
        GDAPIssues         = @($GDAPissues)
        MissingGroups      = @($MissingGroups)
        Memberships        = @($SAMUserMemberships + $NestedGroups)
        CIPPGroupCount     = $CIPPGroupCount
        RoleMappingResults = @($RoleMappingResults)
    }

    $Table = Get-CIPPTable -TableName AccessChecks
    $CacheRowKey = if ($IsPrimaryPartner) { 'GDAPRelationships' } else { "GDAPRelationships-$PartnerTenantId" }
    $Data = Get-CIPPAzDataTableEntity @Table -Filter "PartitionKey eq 'AccessCheck' and RowKey eq '$CacheRowKey'"

    if ($Data) {
        $Data.Data = [string](ConvertTo-Json -InputObject $GDAPRelationships -Depth 10 -Compress)
    } else {
        $Data = @{
            PartitionKey = 'AccessCheck'
            RowKey       = $CacheRowKey
            Data         = [string](ConvertTo-Json -InputObject $GDAPRelationships -Depth 10 -Compress)
        }
    }
    try {
        Add-CIPPAzDataTableEntity @Table -Entity $Data -Force
    } catch {}

    return $GDAPRelationships
}
