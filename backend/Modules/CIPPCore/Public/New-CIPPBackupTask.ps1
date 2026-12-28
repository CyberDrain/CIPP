function New-CIPPBackupTask {
    <#
    .SYNOPSIS
        Emits the entries of one tenant backup item to the pipeline, as they are read.
    .FUNCTIONALITY
        Internal
    #>
    [CmdletBinding()]
    param (
        $Task,
        $TenantFilter
    )

    switch ($Task) {
        'CippCustomVariables' {
            $ReplaceTable = Get-CIPPTable -tablename 'CippReplacemap'

            # Get tenant-specific variables
            $Tenant = Get-Tenants -TenantFilter $TenantFilter
            $CustomerId = $Tenant.customerId
            Get-CIPPAzDataTableEntity @ReplaceTable -Filter "PartitionKey eq '$CustomerId'"

            # If backing up AllTenants, also get global variables
            if ($TenantFilter -eq 'AllTenants') {
                Get-CIPPAzDataTableEntity @ReplaceTable -Filter "PartitionKey eq 'AllTenants'"
            }
        }
        'users' {
            $ExcludedProperties = @('mail', 'provisionedPlans', 'onPrem*', '*passwordProfile*', '*serviceProvisioningErrors*', 'isLicenseReconciliationNeeded', 'isManagementRestricted', 'isResourceAccount', '*date*', '*external*', 'identities', 'deletedDateTime', 'imAddresses', 'isSipEnabled', 'assignedPlans', 'cloudRealtimeCommunicationInfo', 'deviceKeys', 'provisionedPlan', 'securityIdentifier')
            $KeepProperty = @{}
            New-GraphGetRequest -uri 'https://graph.microsoft.com/beta/users?$top=999' -tenantid $TenantFilter -Stream | & {
                process {
                    $Kept = [ordered]@{}
                    foreach ($Property in $_.PSObject.Properties) {
                        $Keep = $KeepProperty[$Property.Name]
                        if ($null -eq $Keep) {
                            $Name = $Property.Name
                            $Keep = $KeepProperty[$Name] = -not $ExcludedProperties.Where({ $Name -like $_ }, 'First')
                        }
                        if ($Keep) { $Kept[$Property.Name] = $Property.Value }
                    }
                    [pscustomobject]$Kept
                }
            }
        }
        'groups' {
            New-GraphGetRequest -uri 'https://graph.microsoft.com/beta/groups?$top=999' -tenantid $TenantFilter -Stream
        }
        'ca' {
            $preloadedUsers = New-GraphGetRequest -uri "https://graph.microsoft.com/beta/users?`$top=999&`$select=displayName,id" -tenantid $TenantFilter
            $preloadedGroups = New-GraphGetRequest -uri "https://graph.microsoft.com/beta/groups?`$top=999&`$select=displayName,id" -tenantid $TenantFilter
            $Policies = New-GraphGetRequest -uri 'https://graph.microsoft.com/beta/conditionalAccess/policies?$top=999' -tenantid $TenantFilter -AsApp $true
            foreach ($policy in $policies) {
                try {
                    New-CIPPCATemplate -TenantFilter $TenantFilter -JSON $policy -preloadedUsers $preloadedUsers -preloadedGroups $preloadedGroups
                } catch {
                    "Failed to create a template of the Conditional Access Policy with ID: $($policy.id). Error: $($_.Exception.Message)"
                }
            }
        }
        'intuneconfig' {
            $GraphURLS = @("https://graph.microsoft.com/beta/deviceManagement/deviceConfigurations?`$select=id,displayName,lastModifiedDateTime,roleScopeTagIds,microsoft.graph.unsupportedDeviceConfiguration/originalEntityTypeName&`$expand=assignments&top=1000"
                'https://graph.microsoft.com/beta/deviceManagement/windowsDriverUpdateProfiles'
                "https://graph.microsoft.com/beta/deviceManagement/groupPolicyConfigurations?`$expand=assignments&top=999"
                "https://graph.microsoft.com/beta/deviceAppManagement/mobileAppConfigurations?`$expand=assignments&`$filter=microsoft.graph.androidManagedStoreAppConfiguration/appSupportsOemConfig%20eq%20true"
                'https://graph.microsoft.com/beta/deviceManagement/configurationPolicies'
                'https://graph.microsoft.com/beta/deviceManagement/windowsFeatureUpdateProfiles'
                'https://graph.microsoft.com/beta/deviceManagement/windowsQualityUpdatePolicies'
                'https://graph.microsoft.com/beta/deviceManagement/windowsQualityUpdateProfiles'
                'https://graph.microsoft.com/beta/deviceManagement/hardwareConfigurations'
            )

            foreach ($url in $GraphURLS) {
                try {
                    $Policies = New-GraphGetRequest -uri "$($url)" -tenantid $TenantFilter
                    $URLName = (($url).split('?') | Select-Object -First 1) -replace 'https://graph.microsoft.com/beta/deviceManagement/', ''
                    foreach ($Policy in $Policies) {
                        try {
                            New-CIPPIntuneTemplate -TenantFilter $TenantFilter -URLName $URLName -ID $Policy.ID
                        } catch {
                            $ErrorMessage = Get-NormalizedError -Message $_.Exception.Message
                            "Failed to create a template of the Intune Configuration Policy with ID: $($Policy.id). Error: $ErrorMessage"
                        }
                    }
                } catch {
                    Write-Information "Failed to backup $url"
                }
            }
        }
        'intunecompliance' {
            New-GraphGetRequest -uri 'https://graph.microsoft.com/beta/deviceManagement/deviceCompliancePolicies?$top=999' -tenantid $TenantFilter | ForEach-Object {
                New-CIPPIntuneTemplate -TenantFilter $TenantFilter -URLName 'deviceCompliancePolicies' -ID $_.ID
            }
        }

        'intuneprotection' {
            New-GraphGetRequest -uri 'https://graph.microsoft.com/beta/deviceAppManagement/managedAppPolicies?$top=999' -tenantid $TenantFilter | ForEach-Object {
                # The listing is the only place the concrete type is visible; without it the
                # capture reads back a policy that does not say which platform it is for.
                New-CIPPIntuneTemplate -TenantFilter $TenantFilter -URLName 'managedAppPolicies' -ID $_.ID -ODataType $_.'@odata.type'
            }
        }

        'antispam' {
            $Policies = New-ExoRequest -tenantid $Tenantfilter -cmdlet 'Get-HostedContentFilterPolicy' | Select-Object * -ExcludeProperty *odata*, *data.type* | ForEach-Object {
                $_.psobject.properties | Where-Object { $null -eq $_.Value } | ForEach-Object {
                    $_.psobject.properties.Remove($_.Name)
                }
                $_
            }

            $Rules = New-ExoRequest -tenantid $Tenantfilter -cmdlet 'Get-HostedContentFilterRule' | Select-Object * -ExcludeProperty *odata*, *data.type* | ForEach-Object {
                $_.psobject.properties | Where-Object { $null -eq $_.Value } | ForEach-Object {
                    $_.psobject.properties.Remove($_.Name)
                }
                $_
            }

            @{ policies = $Policies; rules = $Rules } | ConvertTo-Json -Depth 10
        }

        'antiphishing' {
            $Policies = New-ExoRequest -tenantid $Tenantfilter -cmdlet 'Get-AntiPhishPolicy' | Select-Object * -ExcludeProperty *odata*, *data.type* | ForEach-Object {
                $_.psobject.properties | Where-Object { $null -eq $_.Value } | ForEach-Object {
                    $_.psobject.properties.Remove($_.Name)
                }
                $_
            }

            $Rules = New-ExoRequest -tenantid $Tenantfilter -cmdlet 'Get-AntiPhishRule' | Select-Object * -ExcludeProperty *odata*, *data.type* | ForEach-Object {
                $_.psobject.properties | Where-Object { $null -eq $_.Value } | ForEach-Object {
                    $_.psobject.properties.Remove($_.Name)
                }
                $_
            }

            @{ policies = $Policies; rules = $Rules } | ConvertTo-Json -Depth 10
        }

        'teamsvoice' {
            # Keep only what assignNumber can recreate: numbers held by a user or resource account.
            # Unassigned numbers carry nothing to restore; policyAssigned targets a shared-calling policy.
            New-GraphGetRequest -uri 'https://graph.microsoft.com/v1.0/admin/teams/telephoneNumberManagement/numberAssignments' -tenantid $TenantFilter |
                Where-Object { $_.assignmentStatus -in @('userAssigned', 'voiceApplicationAssigned') -and $_.assignmentTargetId } |
                Select-Object telephoneNumber, assignmentTargetId, assignmentStatus, assignmentCategory, numberType, locationId
        }

        'CippWebhookAlerts' {
            # Alerts can be stored under the tenant's initial domain or its customerId
            $TenantKeys = (Get-CIPPTenantPartitionKey -TenantFilter $TenantFilter).All
            $WebhookTable = Get-CIPPTable -TableName 'WebhookRules'
            Get-CIPPAzDataTableEntity @WebhookTable | Where-Object { @(($_.Tenants | ConvertFrom-Json).value).Where({ $_ -in $TenantKeys }) }
        }
        'CippScriptedAlerts' {
            $TenantKeys = (Get-CIPPTenantPartitionKey -TenantFilter $TenantFilter).All
            $ScheduledTasks = Get-CIPPTable -TableName 'ScheduledTasks'
            Get-CIPPAzDataTableEntity @ScheduledTasks -Filter "PartitionKey eq 'ScheduledTask' and (Hidden eq true or Hidden eq 'True')" | Where-Object { $_.command -like 'Get-CippAlert*' -and $_.Tenant -in $TenantKeys }
        }
    }
}
