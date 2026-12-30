# Pester tests for Invoke-ListIntunePolicyFailures
# Validates the failing-only list, the policy drill-down, and the conflict and deleted-policy lookups

BeforeAll {
    $RepoRoot = Split-Path -Parent (Split-Path -Parent (Split-Path -Parent $PSCommandPath))
    $FunctionPath = Get-ChildItem -Path (Join-Path $RepoRoot 'Modules') -Recurse -Filter 'Invoke-ListIntunePolicyFailures.ps1' -File -ErrorAction SilentlyContinue |
        Select-Object -First 1 -ExpandProperty FullName
    if (-not $FunctionPath) { throw 'Could not locate Invoke-ListIntunePolicyFailures.ps1 under Modules/' }

    class HttpResponseContext {
        [int]$StatusCode
        [object]$Body
    }

    function Get-CippException { param($Exception) [pscustomobject]@{ NormalizedError = "$Exception" } }
    # Rows per report action name, or per policy id (device id for the per-device report) when the value is a
    # hashtable; a scriptblock throws to simulate a failed report
    function Get-CIPPIntuneReportRows {
        param($TenantFilter, $Uri, $Filter, $Select, $OrderBy, $PageSize)
        $Name = ($Uri -split '/')[-1]
        $script:reportCalls += , @{ Name = $Name; Filter = $Filter }
        $Rows = $script:reports[$Name]
        if ($Rows -is [hashtable]) {
            $Key = if ($Filter -match "PolicyId eq '([^']+)'") { $Matches[1] } elseif ($Filter -match "IntuneDeviceId eq '([^']+)'") { $Matches[1] }
            $Rows = $Rows[$Key]
        }
        # per user context, when a policy's rows are themselves keyed by user id
        if ($Rows -is [hashtable]) { $Rows = if ($Filter -match "UserId eq '([^']+)'") { $Rows[$Matches[1]] } }
        if ($Rows -is [scriptblock]) { throw 'report down' }
        , @($Rows)
    }
    # The opened policy with its setting definitions, or the tenant's current settings catalog policies
    function New-GraphGetRequest {
        param($uri, $tenantid)
        if ($uri -match "configurationPolicies\('") { return $script:ownPolicy }
        @($script:existingPolicies | ForEach-Object { [pscustomobject]@{ id = $_ } })
    }
    function New-GraphBulkRequest {
        param($tenantid, $Requests)
        $script:bulkRequests += , @($Requests)
        # The real helper writes each response to the pipeline, not one wrapped array. A "settings:<id>" entry
        # answers the lookup that expands a policy's settings, when it must differ from the plain lookup.
        @($Requests | ForEach-Object {
                $Override = if ($_.url -match 'expand=settings') { $script:bulkResponses["settings:$($_.id)"] }
                $Override ?? $script:bulkResponses[[string]$_.id]
            } | Where-Object { $_ })
    }

    . $FunctionPath
    . (Join-Path $RepoRoot 'Modules/CIPPCore/Public/Get-CippBulkStatusCode.ps1')
    . (Join-Path $RepoRoot 'Modules/CIPPCore/Public/Get-CIPPIntuneSettingDefinitionId.ps1')

    function New-Request {
        param($Query)
        [pscustomobject]@{
            Params  = @{ CIPPEndpoint = 'ListIntunePolicyFailures' }
            Headers = @{ Authorization = 'token' }
            Query   = [pscustomobject](@{ tenantFilter = 'contoso.onmicrosoft.com' } + $Query)
        }
    }
}

Describe 'Invoke-ListIntunePolicyFailures' {
    BeforeEach {
        $script:reportCalls = @()
        $script:bulkRequests = @()
        $script:bulkResponses = @{}
        $script:reports = @{}
        $script:policy = '11111111-1111-1111-1111-111111111111'
        $script:other = '22222222-2222-2222-2222-222222222222'
        $script:existingPolicies = @($policy, $other, '33333333-3333-3333-3333-333333333333')
    }

    Context 'list mode' {
        It 'returns only policies with error or conflict devices, mapped to CIPP names' {
            $script:reports['getConfigurationPolicyNonComplianceSummaryReport'] = @(
                [pscustomobject]@{ PolicyId = 'a'; PolicyName = 'Healthy'; PolicyBaseTypeName = 'DeviceManagementConfigurationPolicy'; NumberOfErrorDevices = 0; NumberOfConflictDevices = 0; NumberOfCompliantDevices = 5; UnifiedPolicyType_loc = 'Settings catalog'; UnifiedPolicyPlatformType_loc = 'Windows 10 and later' }
                [pscustomobject]@{ PolicyId = 'b'; PolicyName = 'Broken'; PolicyBaseTypeName = 'Microsoft.Management.Services.Api.DeviceConfiguration'; NumberOfErrorDevices = 2; NumberOfConflictDevices = 1; NumberOfCompliantDevices = 3; UnifiedPolicyType_loc = 'Device restrictions'; UnifiedPolicyPlatformType_loc = 'Windows 10 and later' }
            )

            $response = Invoke-ListIntunePolicyFailures -Request (New-Request @{}) -TriggerMetadata $null

            $response.StatusCode | Should -Be ([System.Net.HttpStatusCode]::OK)
            @($response.Body.Results).Count | Should -Be 1
            $response.Body.Results[0].id | Should -Be 'b'
            $response.Body.Results[0].displayName | Should -Be 'Broken'
            $response.Body.Results[0].URLName | Should -Be 'deviceConfigurations'
            $response.Body.Results[0].PolicyTypeName | Should -Be 'Device restrictions'
            $response.Body.Results[0].errorDevices | Should -Be 2
            $reportCalls[0].Filter | Should -Match "PolicyBaseTypeName eq 'DeviceManagementConfigurationPolicy'"
        }

        It 'answers the pre-tenant first render with an empty list' {
            $request = New-Request @{}
            $request.Query.tenantFilter = $null

            $response = Invoke-ListIntunePolicyFailures -Request $request -TriggerMetadata $null

            $response.StatusCode | Should -Be ([System.Net.HttpStatusCode]::OK)
            @($response.Body.Results).Count | Should -Be 0
            $reportCalls.Count | Should -Be 0
        }

        It 'returns 500 with the reason when the report fails' {
            $script:reports['getConfigurationPolicyNonComplianceSummaryReport'] = { throw }

            $response = Invoke-ListIntunePolicyFailures -Request (New-Request @{}) -TriggerMetadata $null

            $response.StatusCode | Should -Be ([System.Net.HttpStatusCode]::InternalServerError)
            $response.Body.Results | Should -Match 'report down'
        }
    }

    Context 'detail mode' {
        BeforeEach {
            $script:reports['getConfigurationPolicyNonComplianceReport'] = @(
                [pscustomobject]@{ IntuneDeviceId = 'd1'; UserId = 'u1'; DeviceName = 'PC1'; ReportStatus = 'Conflict' }
                [pscustomobject]@{ IntuneDeviceId = 'd2'; UserId = 'u2'; DeviceName = 'PC2'; ReportStatus = 'Error' }
                [pscustomobject]@{ IntuneDeviceId = 'd3'; UserId = 'u3'; DeviceName = 'PC3'; ReportStatus = 'Succeeded' }
            )
            $script:reports['getConfigurationPolicySettingsDeviceSummaryReport'] = @(
                [pscustomobject]@{ SettingId = 's-ok'; SettingName = 'Fine'; NumberOfErrorDevices = 0; NumberOfConflictDevices = 0 }
                [pscustomobject]@{ SettingId = 's-fw'; SettingName = 'Firewall'; NumberOfErrorDevices = 1; NumberOfConflictDevices = 1 }
            )
        }

        It 'rejects detail without a policyId, with or without a tenant' -ForEach @(
            @{ Tenant = 'contoso.onmicrosoft.com' }, @{ Tenant = 'AllTenants' }, @{ Tenant = $null }
        ) {
            $request = New-Request @{ detail = 'device' }
            $request.Query.tenantFilter = $Tenant

            $response = Invoke-ListIntunePolicyFailures -Request $request -TriggerMetadata $null

            $response.StatusCode | Should -Be ([System.Net.HttpStatusCode]::BadRequest)
            $reportCalls.Count | Should -Be 0
        }

        It 'rejects a policyId that is not a GUID' {
            $response = Invoke-ListIntunePolicyFailures -Request (New-Request @{ policyId = 'abc' }) -TriggerMetadata $null

            $response.StatusCode | Should -Be ([System.Net.HttpStatusCode]::BadRequest)
            $reportCalls.Count | Should -Be 0
        }

        It 'rejects an unknown detail and a partnerIds entry that is not a GUID' {
            $response = Invoke-ListIntunePolicyFailures -Request (New-Request @{ policyId = $policy; detail = 'everything' }) -TriggerMetadata $null
            $response.StatusCode | Should -Be ([System.Net.HttpStatusCode]::BadRequest)

            $response = Invoke-ListIntunePolicyFailures -Request (New-Request @{ policyId = $policy; detail = 'deletedPolicies'; partnerIds = "$other,' or 1 eq 1" }) -TriggerMetadata $null
            $response.StatusCode | Should -Be ([System.Net.HttpStatusCode]::BadRequest)

            $response = Invoke-ListIntunePolicyFailures -Request (New-Request @{ policyId = $policy; detail = 'device'; deviceId = $other; userId = "' or 1 eq 1" }) -TriggerMetadata $null
            $response.StatusCode | Should -Be ([System.Net.HttpStatusCode]::BadRequest)

            # without a policy the request would fall through to the policy list and look like an answer
            $response = Invoke-ListIntunePolicyFailures -Request (New-Request @{ detail = 'device'; deviceId = $other; userId = $other }) -TriggerMetadata $null
            $response.StatusCode | Should -Be ([System.Net.HttpStatusCode]::BadRequest)
            $reportCalls.Count | Should -Be 0
        }

        It 'keeps only error and conflict devices and failing settings, without any conflict lookup' {
            $response = Invoke-ListIntunePolicyFailures -Request (New-Request @{ policyId = $policy; policyBaseTypeName = 'DeviceManagementConfigurationPolicy' }) -TriggerMetadata $null

            $response.Body.Results.errors.Count | Should -Be 0 -Because ($response.Body.Results.errors | ConvertTo-Json -Compress)
            $response.StatusCode | Should -Be ([System.Net.HttpStatusCode]::OK)
            @($response.Body.Results.devices).DeviceName | Should -Be @('PC1', 'PC2')
            @($response.Body.Results.settings).Count | Should -Be 1
            $response.Body.Results.settings[0].settingName | Should -Be 'Firewall'
            $response.Body.Results.settings[0].conflictDevices | Should -Be 1
            $reportCalls[0].Filter | Should -Be "(PolicyId eq '$policy')"
            # the drawer's first request stays two report calls however many devices are in conflict
            $reportCalls.Count | Should -Be 2
            $bulkRequests.Count | Should -Be 0
        }

        It 'reports a failed sub-call in errors instead of failing the response' {
            $script:reports['getConfigurationPolicySettingsDeviceSummaryReport'] = { throw }

            $response = Invoke-ListIntunePolicyFailures -Request (New-Request @{ policyId = $policy; policyBaseTypeName = 'DeviceConfigurationAdmxPolicy' }) -TriggerMetadata $null

            $response.StatusCode | Should -Be ([System.Net.HttpStatusCode]::MultiStatus)
            $response.Body.Results.errors.settings | Should -Match 'report down'
            @($response.Body.Results.devices).Count | Should -Be 2
        }
    }

    Context 'classic profile conflicts' {
        BeforeEach {
            $script:classic = @{ policyId = $policy; policyBaseTypeName = 'Microsoft.Management.Services.Api.DeviceConfiguration'; detail = 'conflicts' }
            $script:reports['getConfigurationPolicyNonComplianceReport'] = @(
                [pscustomobject]@{ IntuneDeviceId = 'd1'; UserId = 'u1'; DeviceName = 'PC1'; ReportStatus = 'Conflict' }
                [pscustomobject]@{ IntuneDeviceId = 'd1'; UserId = '00000000-0000-0000-0000-000000000000'; DeviceName = 'PC1'; ReportStatus = 'Conflict' }
            )
        }

        It 'pairs by the other profiles conflicting on the same setting path' {
            # Intune's settingStates.sources only names the policy itself, so pairing comes from the device's other profiles
            $third = '33333333-3333-3333-3333-333333333333'
            $path = './Vendor/MSFT/Policy/Config/Defender/AVGCPULoadFactor'
            $script:bulkResponses['d1'] = [pscustomobject]@{ id = 'd1'; status = 200; body = [pscustomobject]@{ value = @(
                        [pscustomobject]@{ id = $policy; displayName = 'Me'; state = 'conflict' }
                        [pscustomobject]@{ id = $other; displayName = 'Other profile'; state = 'conflict' }
                        [pscustomobject]@{ id = $third; displayName = 'Unrelated'; state = 'conflict' }
                        [pscustomobject]@{ id = '44444444-4444-4444-4444-444444444444'; displayName = 'Healthy'; state = 'compliant' }
                    )
                }
            }
            $ownState = [pscustomobject]@{ setting = $path; settingName = 'Windows10GeneralConfiguration.DefenderScanMaxCpu'; state = 'conflict'; sources = @([pscustomobject]@{ id = $policy; displayName = $null }) }
            $script:bulkResponses["d1/$policy"] = [pscustomobject]@{ id = "d1/$policy"; status = 200; body = [pscustomobject]@{ value = @($ownState, $ownState) } }
            $script:bulkResponses["d1/$other"] = [pscustomobject]@{ id = "d1/$other"; status = 200; body = [pscustomobject]@{ value = @([pscustomobject]@{ setting = $path; state = 'conflict' }) } }
            $script:bulkResponses["d1/$third"] = [pscustomobject]@{ id = "d1/$third"; status = 200; body = [pscustomobject]@{ value = @([pscustomobject]@{ setting = './Vendor/MSFT/Policy/Config/Other'; state = 'conflict' }) } }

            $response = Invoke-ListIntunePolicyFailures -Request (New-Request $classic) -TriggerMetadata $null

            $response.StatusCode | Should -Be ([System.Net.HttpStatusCode]::OK) -Because "$($response.Body.Results)"
            # one device despite two user rows, and only the profiles in conflict on it
            @($bulkRequests[0]).url | Should -Be @('/deviceManagement/managedDevices/d1/deviceConfigurationStates')
            @($bulkRequests[1]).url | Sort-Object | Should -Be @(
                "/deviceManagement/managedDevices/d1/deviceConfigurationStates/$policy/settingStates"
                "/deviceManagement/managedDevices/d1/deviceConfigurationStates/$other/settingStates"
                "/deviceManagement/managedDevices/d1/deviceConfigurationStates/$third/settingStates"
            )
            @($response.Body.Results.settings).Count | Should -Be 1
            $response.Body.Results.settings[0].settingName | Should -Be 'DefenderScanMaxCpu'
            $response.Body.Results.settings[0].conflictDevices | Should -Be 1
            @($response.Body.Results.settings[0].conflictingPolicies.name) | Should -Be @('Other profile')
            $response.Body.Results.conflictDevices | Should -Be 1
        }

        It 'fails the lookup when Intune refuses a device, instead of answering with part of it' {
            $script:bulkResponses['d1'] = [pscustomobject]@{ id = 'd1'; status = 403; body = [pscustomobject]@{ error = [pscustomobject]@{ message = 'Forbidden' } } }

            $response = Invoke-ListIntunePolicyFailures -Request (New-Request $classic) -TriggerMetadata $null

            $response.StatusCode | Should -Be ([System.Net.HttpStatusCode]::InternalServerError)
            $response.Body.Results | Should -Match 'Intune refused the lookup of d1: Forbidden'
        }

        It 'fails the lookup when a device gets no reply or only part of one' -ForEach @(
            @{ Reply = $null; Message = 'did not answer the lookup of d1' }
            @{ Reply = [pscustomobject]@{ id = 'd1'; status = 200; PagingIncomplete = $true; PagingError = 'page 2 lost'; body = [pscustomobject]@{ value = @() } }; Message = 'only part of d1: page 2 lost' }
        ) {
            $script:bulkResponses['d1'] = $Reply

            $response = Invoke-ListIntunePolicyFailures -Request (New-Request $classic) -TriggerMetadata $null

            $response.StatusCode | Should -Be ([System.Net.HttpStatusCode]::InternalServerError)
            $response.Body.Results | Should -Match $Message
        }
    }

    Context 'settings catalog conflicts' {
        BeforeEach {
            $script:third = '33333333-3333-3333-3333-333333333333'
            $script:catalog = @{ policyId = $policy; policyBaseTypeName = 'DeviceManagementConfigurationPolicy'; detail = 'conflicts' }
            $script:firewall = 'device_vendor_msft_firewall_enable'
            $script:logging = 'device_vendor_msft_logging'
            # The reports name a setting by its definition display name, not its id
            $script:ownPolicy = [pscustomobject]@{ id = $policy; name = 'Me'; settings = @(
                    [pscustomobject]@{ settingInstance = [pscustomobject]@{ settingDefinitionId = $firewall }; settingDefinitions = @([pscustomobject]@{ id = $firewall; displayName = 'Firewall' }) }
                    [pscustomobject]@{ settingInstance = [pscustomobject]@{ settingDefinitionId = $logging }; settingDefinitions = @([pscustomobject]@{ id = $logging; displayName = 'Logging' }) }
                )
            }
            $script:reports['getConfigurationPolicyNonComplianceSummaryReport'] = @(
                [pscustomobject]@{ PolicyId = $policy; NumberOfConflictDevices = 2 }
                [pscustomobject]@{ PolicyId = $other; NumberOfConflictDevices = 2 }
                [pscustomobject]@{ PolicyId = $third; NumberOfConflictDevices = 0 }
            )
            # d1 twice: the report repeats a device per user context
            $script:reports['getConfigurationPolicyNonComplianceReport'] = @{
                $policy = @(
                    [pscustomobject]@{ IntuneDeviceId = 'd1'; UserId = 'u1'; ReportStatus = 'Conflict' }
                    [pscustomobject]@{ IntuneDeviceId = 'd1'; UserId = 'u9'; ReportStatus = 'Conflict' }
                    [pscustomobject]@{ IntuneDeviceId = 'd2'; UserId = 'u2'; ReportStatus = 'Conflict' }
                    [pscustomobject]@{ IntuneDeviceId = 'd3'; UserId = 'u3'; ReportStatus = 'Error' }
                )
                $other  = @(
                    [pscustomobject]@{ IntuneDeviceId = 'd1'; UserId = 'u1'; ReportStatus = 'Conflict' }
                    [pscustomobject]@{ IntuneDeviceId = 'd1'; UserId = 'u9'; ReportStatus = 'Conflict' }
                    [pscustomobject]@{ IntuneDeviceId = 'd2'; UserId = 'u2'; ReportStatus = 'Succeeded' }
                    [pscustomobject]@{ IntuneDeviceId = 'd8'; UserId = 'u8'; ReportStatus = 'Conflict' }
                )
            }
            $script:reports['getConfigurationPolicySettingsDeviceSummaryReport'] = @{
                $policy = @(
                    [pscustomobject]@{ SettingName = 'Firewall'; NumberOfConflictDevices = 2 }
                    [pscustomobject]@{ SettingName = 'Logging'; NumberOfConflictDevices = 0 }
                )
                $other  = @()
            }
            $script:bulkResponses[$other] = [pscustomobject]@{ id = $other; status = 200; body = [pscustomobject]@{ name = 'Other catalog'; settings = @(
                        [pscustomobject]@{ settingInstance = [pscustomobject]@{ settingDefinitionId = $firewall } }
                        [pscustomobject]@{ settingInstance = [pscustomobject]@{ settingDefinitionId = $logging } }
                    )
                }
            }
        }

        It 'names a policy that sets a failing setting and is in conflict on the same devices, counted per device' {
            $response = Invoke-ListIntunePolicyFailures -Request (New-Request $catalog) -TriggerMetadata $null

            $response.StatusCode | Should -Be ([System.Net.HttpStatusCode]::OK) -Because "$($response.Body.Results)"
            # Logging is shared too, but neither report counts it as failing
            @($response.Body.Results.settings).settingName | Should -Be @('Firewall')
            $partner = @($response.Body.Results.settings[0].conflictingPolicies)
            $partner.Count | Should -Be 1
            $partner[0].id | Should -Be $other
            $partner[0].name | Should -Be 'Other catalog'
            $partner[0].devices | Should -Be 1
            $response.Body.Results.conflictDevices | Should -Be 2
            $response.Body.Results.unexplainedDevices | Should -Be 1
            @($response.Body.Results.partnerIds) | Should -Be @($other)
        }

        It 'does not ask per device, and skips policies with no devices in conflict' {
            $null = Invoke-ListIntunePolicyFailures -Request (New-Request $catalog) -TriggerMetadata $null

            $reportCalls.Name | Should -Not -Contain 'getConfigurationSettingNonComplianceReport'
            $reportCalls.Name | Should -Not -Contain 'getConfigurationPoliciesReportForDevice'
            @($bulkRequests | ForEach-Object { $_.id }) | Should -Be @($other)
        }

        It 'does not name a policy that is in conflict on other devices only' {
            $script:reports['getConfigurationPolicyNonComplianceReport'][$other] = @(
                [pscustomobject]@{ IntuneDeviceId = 'd8'; UserId = 'u8'; ReportStatus = 'Conflict' }
            )

            $response = Invoke-ListIntunePolicyFailures -Request (New-Request $catalog) -TriggerMetadata $null

            $response.StatusCode | Should -Be ([System.Net.HttpStatusCode]::OK) -Because "$($response.Body.Results)"
            @($response.Body.Results.settings).settingName | Should -Be @('Firewall')
            @($response.Body.Results.settings[0].conflictingPolicies).Count | Should -Be 0
            @($response.Body.Results.partnerIds).Count | Should -Be 0
            $response.Body.Results.unexplainedDevices | Should -Be 2
        }

        It 'pairs on a setting only the other policy reports as failing' {
            # Intune can count the conflict on one side only: this policy's setting report shows nothing failing
            $script:reports['getConfigurationPolicySettingsDeviceSummaryReport'][$policy] = @()
            $script:reports['getConfigurationPolicySettingsDeviceSummaryReport'][$other] = @(
                [pscustomobject]@{ SettingName = 'Logging'; NumberOfConflictDevices = 1 }
            )

            $response = Invoke-ListIntunePolicyFailures -Request (New-Request $catalog) -TriggerMetadata $null

            $response.StatusCode | Should -Be ([System.Net.HttpStatusCode]::OK) -Because "$($response.Body.Results)"
            @($response.Body.Results.settings).settingName | Should -Be @('Logging')
            @($response.Body.Results.settings[0].conflictingPolicies.name) | Should -Be @('Other catalog')
        }

        It 'leaves the devices unexplained when the shared setting is failing in neither report' {
            $script:reports['getConfigurationPolicySettingsDeviceSummaryReport'][$policy] = @()

            $response = Invoke-ListIntunePolicyFailures -Request (New-Request $catalog) -TriggerMetadata $null

            @($response.Body.Results.settings).Count | Should -Be 0
            @($response.Body.Results.partnerIds).Count | Should -Be 0
            $response.Body.Results.unexplainedDevices | Should -Be 2
        }

        It 'finds a shared setting that sits under a parent setting' {
            $script:bulkResponses[$other] = [pscustomobject]@{ id = $other; status = 200; body = [pscustomobject]@{ name = 'Other catalog'; settings = @(
                        [pscustomobject]@{ settingInstance = [pscustomobject]@{ settingDefinitionId = 'parent'; choiceSettingValue = [pscustomobject]@{ children = @(
                                        [pscustomobject]@{ settingDefinitionId = 'group'; groupSettingCollectionValue = @([pscustomobject]@{ children = @([pscustomobject]@{ settingDefinitionId = $firewall }) }) }
                                    )
                                }
                            }
                        }
                    )
                }
            }

            $response = Invoke-ListIntunePolicyFailures -Request (New-Request $catalog) -TriggerMetadata $null

            @($response.Body.Results.settings[0].conflictingPolicies.name) | Should -Be @('Other catalog')
        }

        It 'does not pair on a definition the opened policy only carries as metadata' {
            # Firewall comes along in the expansion without being configured
            $script:ownPolicy = [pscustomobject]@{ id = $policy; name = 'Me'; settings = @(
                    [pscustomobject]@{ settingInstance = [pscustomobject]@{ settingDefinitionId = $logging }; settingDefinitions = @(
                            [pscustomobject]@{ id = $logging; displayName = 'Logging' }
                            [pscustomobject]@{ id = $firewall; displayName = 'Firewall' }
                        )
                    }
                )
            }
            $script:bulkResponses[$other] = [pscustomobject]@{ id = $other; status = 200; body = [pscustomobject]@{ name = 'Other catalog'; settings = @([pscustomobject]@{ settingInstance = [pscustomobject]@{ settingDefinitionId = $firewall } }) } }

            $response = Invoke-ListIntunePolicyFailures -Request (New-Request $catalog) -TriggerMetadata $null

            $response.StatusCode | Should -Be ([System.Net.HttpStatusCode]::OK) -Because "$($response.Body.Results)"
            @($response.Body.Results.partnerIds).Count | Should -Be 0
            @($response.Body.Results.settings[0].conflictingPolicies).Count | Should -Be 0
        }

        It 'names a partner once when two of its definitions share a display name' {
            $twin = 'device_vendor_msft_firewall_enable_v2'
            $script:ownPolicy = [pscustomobject]@{ id = $policy; name = 'Me'; settings = @(
                    [pscustomobject]@{ settingInstance = [pscustomobject]@{ settingDefinitionId = $firewall }; settingDefinitions = @([pscustomobject]@{ id = $firewall; displayName = 'Firewall' }) }
                    [pscustomobject]@{ settingInstance = [pscustomobject]@{ settingDefinitionId = $twin }; settingDefinitions = @([pscustomobject]@{ id = $twin; displayName = 'Firewall' }) }
                )
            }
            $script:bulkResponses[$other] = [pscustomobject]@{ id = $other; status = 200; body = [pscustomobject]@{ name = 'Other catalog'; settings = @(
                        [pscustomobject]@{ settingInstance = [pscustomobject]@{ settingDefinitionId = $firewall } }
                        [pscustomobject]@{ settingInstance = [pscustomobject]@{ settingDefinitionId = $twin } }
                    )
                }
            }

            $response = Invoke-ListIntunePolicyFailures -Request (New-Request $catalog) -TriggerMetadata $null

            @($response.Body.Results.settings[0].conflictingPolicies).Count | Should -Be 1
        }

        It 'skips a deleted policy the summary report still lists' {
            $script:existingPolicies = @($policy)

            $response = Invoke-ListIntunePolicyFailures -Request (New-Request $catalog) -TriggerMetadata $null

            $response.StatusCode | Should -Be ([System.Net.HttpStatusCode]::OK) -Because "$($response.Body.Results)"
            $bulkRequests.Count | Should -Be 0
            $response.Body.Results.unexplainedDevices | Should -Be 2
        }

        It 'fails instead of answering with part of the lookup' -ForEach @(
            @{ Name = 'a partner device report'; Break = { $script:reports['getConfigurationPolicyNonComplianceReport'][$other] = { throw } }; Message = 'report down' }
            @{ Name = 'a refused policy'; Break = { $script:bulkResponses[$other] = [pscustomobject]@{ id = $other; status = 500; body = [pscustomobject]@{ error = [pscustomobject]@{ message = 'Graph down' } } } }; Message = 'Graph down' }
            @{ Name = 'an incomplete policy list'; Break = { $script:existingPolicies = @($other) }; Message = 'incomplete' }
            @{ Name = 'a policy that gets no reply'; Break = { $script:bulkResponses.Remove($other) }; Message = 'did not answer' }
            @{ Name = 'a policy returned without its settings'; Break = { $script:bulkResponses[$other] = [pscustomobject]@{ id = $other; status = 200; body = [pscustomobject]@{ name = 'Other catalog' } } }; Message = 'without its settings' }
        ) {
            . $Break

            $response = Invoke-ListIntunePolicyFailures -Request (New-Request $catalog) -TriggerMetadata $null

            $response.StatusCode | Should -Be ([System.Net.HttpStatusCode]::InternalServerError)
            $response.Body.Results | Should -BeOfType [string]
            $response.Body.Results | Should -Match $Message
        }

        It 'answers a policy with no devices in conflict without looking anything up' {
            $script:reports['getConfigurationPolicyNonComplianceReport'][$policy] = @(
                [pscustomobject]@{ IntuneDeviceId = 'd3'; UserId = 'u3'; ReportStatus = 'Error' }
            )

            $response = Invoke-ListIntunePolicyFailures -Request (New-Request $catalog) -TriggerMetadata $null

            $response.StatusCode | Should -Be ([System.Net.HttpStatusCode]::OK)
            $response.Body.Results.conflictDevices | Should -Be 0
            $reportCalls.Count | Should -Be 1
            $bulkRequests.Count | Should -Be 0
        }
    }

    Context 'deleted policies' {
        BeforeEach {
            $script:deleted = @{ policyId = $policy; policyBaseTypeName = 'DeviceManagementConfigurationPolicy'; detail = 'deletedPolicies'; partnerIds = $other }
            $script:reports['getConfigurationPolicyNonComplianceReport'] = @{
                $policy = @(
                    [pscustomobject]@{ IntuneDeviceId = 'd1'; UserId = 'u1'; ReportStatus = 'Conflict' }
                    [pscustomobject]@{ IntuneDeviceId = 'd2'; UserId = 'u2'; ReportStatus = 'Conflict' }
                    [pscustomobject]@{ IntuneDeviceId = 'd2'; UserId = 'u9'; ReportStatus = 'Conflict' }
                )
                $other  = @([pscustomobject]@{ IntuneDeviceId = 'd1'; UserId = 'u1'; ReportStatus = 'Conflict' })
            }
            $script:gone = '99999999-9999-9999-9999-999999999999'
            # Graph answers a lookup of a deleted settings catalog policy with a 400
            $script:bulkResponses[$gone] = [pscustomobject]@{ id = $gone; status = 400; body = [pscustomobject]@{ error = [pscustomobject]@{ message = 'An error has occurred' } } }
            $script:bulkResponses[$policy] = [pscustomobject]@{ id = $policy; status = 200; body = [pscustomobject]@{ id = $policy } }
            $script:reports['getConfigurationPoliciesReportForDevice'] = @{
                d2 = @(
                    [pscustomobject]@{ PolicyId = $policy; PolicyName = 'Me' }
                    [pscustomobject]@{ PolicyId = '99999999-9999-9999-9999-999999999999'; PolicyName = 'Old policy' }
                )
            }
        }

        It 'checks only the devices no named partner explains, once per device' {
            $response = Invoke-ListIntunePolicyFailures -Request (New-Request $deleted) -TriggerMetadata $null

            $response.StatusCode | Should -Be ([System.Net.HttpStatusCode]::OK) -Because "$($response.Body.Results)"
            @($response.Body.Results.deletedPolicies) | Should -Be @('Old policy')
            $response.Body.Results.devicesChecked | Should -Be 1
            $deviceCalls = @($reportCalls | Where-Object { $_.Name -eq 'getConfigurationPoliciesReportForDevice' })
            $deviceCalls.Count | Should -Be 1
            $deviceCalls[0].Filter | Should -Match "IntuneDeviceId eq 'd2'"
        }

        It 'makes no per-device call when every device is explained' {
            $script:reports['getConfigurationPolicyNonComplianceReport'][$other] = @(
                [pscustomobject]@{ IntuneDeviceId = 'd1'; UserId = 'u1'; ReportStatus = 'Conflict' }
                [pscustomobject]@{ IntuneDeviceId = 'd2'; UserId = 'u2'; ReportStatus = 'Conflict' }
            )

            $response = Invoke-ListIntunePolicyFailures -Request (New-Request $deleted) -TriggerMetadata $null

            @($response.Body.Results.deletedPolicies).Count | Should -Be 0
            $response.Body.Results.devicesChecked | Should -Be 0
            $reportCalls.Name | Should -Not -Contain 'getConfigurationPoliciesReportForDevice'
        }

        It 'calls a policy deleted only when Intune refuses it by id, not because the list lacks it' {
            # an empty list would otherwise turn every policy on the device, the opened one included, into a deleted one
            $script:existingPolicies = @()

            $response = Invoke-ListIntunePolicyFailures -Request (New-Request $deleted) -TriggerMetadata $null

            $response.StatusCode | Should -Be ([System.Net.HttpStatusCode]::OK) -Because "$($response.Body.Results)"
            @($response.Body.Results.deletedPolicies) | Should -Be @('Old policy')
        }

        It 'fails when a missing policy cannot be confirmed as deleted' {
            $script:bulkResponses.Remove($gone)

            $response = Invoke-ListIntunePolicyFailures -Request (New-Request $deleted) -TriggerMetadata $null

            $response.StatusCode | Should -Be ([System.Net.HttpStatusCode]::InternalServerError)
            $response.Body.Results | Should -Match 'did not answer'
        }

        It 'reports no devices checked for a policy type it cannot check' {
            $classicRequest = $deleted.Clone()
            $classicRequest.policyBaseTypeName = 'DeviceConfigurationAdmxPolicy'

            $response = Invoke-ListIntunePolicyFailures -Request (New-Request $classicRequest) -TriggerMetadata $null

            $response.Body.Results.devicesChecked | Should -Be 0
            $reportCalls.Name | Should -Not -Contain 'getConfigurationPoliciesReportForDevice'
        }

        It 'fails when a device cannot be checked, instead of reporting no deleted policies' {
            $script:reports['getConfigurationPoliciesReportForDevice'] = { throw }

            $response = Invoke-ListIntunePolicyFailures -Request (New-Request $deleted) -TriggerMetadata $null

            $response.StatusCode | Should -Be ([System.Net.HttpStatusCode]::InternalServerError)
            $response.Body.Results | Should -Match 'report down'
        }
    }

    Context 'one device' {
        BeforeEach {
            $script:device = 'dddddddd-dddd-dddd-dddd-dddddddddddd'
            $script:user = 'eeeeeeee-eeee-eeee-eeee-eeeeeeeeeeee'
            $script:classicId = '55555555-5555-5555-5555-555555555555'
            $script:gone = '99999999-9999-9999-9999-999999999999'
            $script:one = @{ policyId = $policy; policyBaseTypeName = 'DeviceManagementConfigurationPolicy'; detail = 'device'; deviceId = $device; userId = $user }
            $script:existingPolicies = @($policy, $other)
            $catalogType = 'DeviceManagementConfigurationPolicy'
            # status 2 succeeded, 5 error, 6 conflict; ItemId is the setting definition id
            $script:reports['getConfigurationSettingsReport'] = @{
                $policy = @(
                    [pscustomobject]@{ SettingName = 'Fine'; SettingStatus = 2; ErrorCode = 0; ItemId = 'def_fine' }
                    [pscustomobject]@{ SettingName = 'Firewall'; SettingStatus = 6; ErrorCode = -2016281211; ItemId = 'def_firewall' }
                    [pscustomobject]@{ SettingName = 'Broken'; SettingStatus = 5; ErrorCode = 0; ItemId = 'def_broken' }
                )
                $other  = @([pscustomobject]@{ SettingName = 'Logging'; SettingStatus = 6; ErrorCode = 0; ItemId = 'def_logging' })
            }
            $script:reports['getConfigurationPoliciesReportForDevice'] = @(
                [pscustomobject]@{ PolicyId = $policy; PolicyName = 'Me'; PolicyBaseTypeName = $catalogType; UnifiedPolicyType = 'SettingsCatalog'; ReportStatus = 'Conflict'; UserId = $user }
                [pscustomobject]@{ PolicyId = $other; PolicyName = 'Other catalog'; PolicyBaseTypeName = $catalogType; UnifiedPolicyType = 'SettingsCatalog'; ReportStatus = 'Succeeded'; UserId = $user }
                [pscustomobject]@{ PolicyId = $other; PolicyName = 'Other catalog'; PolicyBaseTypeName = $catalogType; UnifiedPolicyType = 'SettingsCatalog'; ReportStatus = 'Conflict'; UserId = $user }
                [pscustomobject]@{ PolicyId = $classicId; PolicyName = 'Classic profile'; PolicyBaseTypeName = 'Microsoft.Management.Services.Api.DeviceConfiguration'; UnifiedPolicyType = 'DeviceRestrictions'; ReportStatus = 'Conflict'; UserId = $user }
                [pscustomobject]@{ PolicyId = $gone; PolicyName = 'Old policy'; PolicyBaseTypeName = $catalogType; UnifiedPolicyType = 'SettingsCatalog'; ReportStatus = 'Conflict'; UserId = $user }
                [pscustomobject]@{ PolicyId = '44444444-4444-4444-4444-444444444444'; PolicyName = 'Healthy'; PolicyBaseTypeName = $catalogType; UnifiedPolicyType = 'SettingsCatalog'; ReportStatus = 'Succeeded'; UserId = $user }
            )
            $definitions = { param($Ids) [pscustomobject]@{ settings = @($Ids | ForEach-Object { [pscustomobject]@{ settingInstance = [pscustomobject]@{ settingDefinitionId = $_ } } }) } }
            $script:bulkResponses[$policy] = [pscustomobject]@{ id = $policy; status = 200; body = (& $definitions @('def_fine', 'def_firewall', 'def_broken', 'def_logging')) }
            $script:bulkResponses[$other] = [pscustomobject]@{ id = $other; status = 200; body = (& $definitions @('def_firewall', 'def_logging', 'def_unrelated')) }
            # Graph answers a lookup of a deleted settings catalog policy with a 400
            $script:bulkResponses[$gone] = [pscustomobject]@{ id = $gone; status = 400; body = [pscustomobject]@{ error = [pscustomobject]@{ message = 'An error has occurred' } } }
        }

        It 'lists the settings failing on the device and every other policy in conflict there, of any type' {
            $response = Invoke-ListIntunePolicyFailures -Request (New-Request $one) -TriggerMetadata $null

            $response.Body.Results.errors.Count | Should -Be 0 -Because ($response.Body.Results.errors | ConvertTo-Json -Compress)
            $response.StatusCode | Should -Be ([System.Net.HttpStatusCode]::OK)
            $settingCall = @($reportCalls | Where-Object { $_.Name -eq 'getConfigurationSettingsReport' })[0]
            $settingCall.Filter | Should -Be "(PolicyId eq '$policy') and (DeviceId eq '$device') and (UserId eq '$user')"
            $settings = @($response.Body.Results.settings)
            # Logging is in conflict in the other policy's report only
            $settings.settingName | Should -Be @('Firewall', 'Broken', 'Logging')
            # the opened policy does not report Logging as failing here, so the row says whose report it is
            $settings.status | Should -Be @('Conflict', 'Error', 'Conflict in the other policy only')
            $settings[0].errorCode | Should -Be -2016281211
            $settings[1].errorCode | Should -BeNullOrEmpty
            @($settings[0].conflictingPolicies.name) | Should -Be @('Other catalog')
            @($settings[1].conflictingPolicies).Count | Should -Be 0
            @($settings[2].conflictingPolicies.name) | Should -Be @('Other catalog')

            $policies = @($response.Body.Results.policies)
            # one row per policy despite a row per user context, without the opened policy or the healthy one
            $policies.name | Should -Be @('Other catalog', 'Classic profile', 'Old policy')
            $policies.deleted | Should -Be @($false, $false, $true)
            $policies[0].setsFailingSetting | Should -BeTrue
            # not a settings catalog policy, and a deleted one can no longer be read: unknown, not no
            $policies[1].setsFailingSetting | Should -BeNullOrEmpty
            $policies[2].setsFailingSetting | Should -BeNullOrEmpty
            # only a policy the list lacks is asked for by id, and settings are read only for the opened policy and the live partner
            @($bulkRequests[0].id) | Should -Be @($gone)
            @($bulkRequests[1].id) | Sort-Object | Should -Be @($policy, $other)
        }

        It 'reads the other policy in the user context it is in conflict for' {
            # in conflict for the system context only, where it reports Logging; the opened row is a named user
            $system = '00000000-0000-0000-0000-000000000000'
            $script:reports['getConfigurationPoliciesReportForDevice'] = @(
                [pscustomobject]@{ PolicyId = $other; PolicyName = 'Other catalog'; PolicyBaseTypeName = 'DeviceManagementConfigurationPolicy'; UnifiedPolicyType = 'SettingsCatalog'; ReportStatus = 'Succeeded'; UserId = $user }
                [pscustomobject]@{ PolicyId = $other; PolicyName = 'Other catalog'; PolicyBaseTypeName = 'DeviceManagementConfigurationPolicy'; UnifiedPolicyType = 'SettingsCatalog'; ReportStatus = 'Conflict'; UserId = $system }
            )
            $script:reports['getConfigurationSettingsReport'][$policy] = @()
            $script:reports['getConfigurationSettingsReport'][$other] = @{
                $user   = @([pscustomobject]@{ SettingName = 'Logging'; SettingStatus = 2; ErrorCode = 0; ItemId = 'def_logging' })
                $system = @([pscustomobject]@{ SettingName = 'Logging'; SettingStatus = 6; ErrorCode = 0; ItemId = 'def_logging' })
            }

            $response = Invoke-ListIntunePolicyFailures -Request (New-Request $one) -TriggerMetadata $null

            $response.Body.Results.errors.Count | Should -Be 0 -Because ($response.Body.Results.errors | ConvertTo-Json -Compress)
            $response.Body.Results.policies[0].setsFailingSetting | Should -BeTrue
            @($response.Body.Results.settings).settingName | Should -Be @('Logging')
            @($reportCalls | Where-Object { $_.Name -eq 'getConfigurationSettingsReport' -and $_.Filter -match $other }).Filter | Should -Be @("(PolicyId eq '$other') and (DeviceId eq '$device') and (UserId eq '$system')")
        }

        It 'fails the policy table when Intune does not say which user a conflict is for' {
            $script:reports['getConfigurationPoliciesReportForDevice'] = @(
                [pscustomobject]@{ PolicyId = $other; PolicyName = 'Other catalog'; PolicyBaseTypeName = 'DeviceManagementConfigurationPolicy'; UnifiedPolicyType = 'SettingsCatalog'; ReportStatus = 'Conflict' }
            )

            $response = Invoke-ListIntunePolicyFailures -Request (New-Request $one) -TriggerMetadata $null

            $response.Body.Results.errors.policies | Should -Match 'did not say which user'
            $response.Body.Results.policies | Should -BeNullOrEmpty
        }

        It 'says no when a policy in conflict on the device shares no setting in conflict' {
            $script:bulkResponses[$other] = [pscustomobject]@{ id = $other; status = 200; body = [pscustomobject]@{ settings = @([pscustomobject]@{ settingInstance = [pscustomobject]@{ settingDefinitionId = 'def_unrelated' } }) } }
            $script:reports['getConfigurationSettingsReport'][$other] = @([pscustomobject]@{ SettingName = 'Unrelated'; SettingStatus = 6; ErrorCode = 0; ItemId = 'def_unrelated' })

            $response = Invoke-ListIntunePolicyFailures -Request (New-Request $one) -TriggerMetadata $null

            $response.Body.Results.policies[0].setsFailingSetting | Should -BeFalse
            $response.Body.Results.policies[0].setsFailingSetting | Should -Not -BeNullOrEmpty
            @($response.Body.Results.settings).settingName | Should -Be @('Firewall', 'Broken')
        }

        It 'lists the policies in conflict for a policy type without setting detail' {
            $admx = $one.Clone()
            $admx.policyBaseTypeName = 'DeviceConfigurationAdmxPolicy'

            $response = Invoke-ListIntunePolicyFailures -Request (New-Request $admx) -TriggerMetadata $null

            $response.StatusCode | Should -Be ([System.Net.HttpStatusCode]::OK)
            @($response.Body.Results.policies).Count | Should -Be 3
            $response.Body.Results.policies[0].setsFailingSetting | Should -BeNullOrEmpty
            @($bulkRequests | ForEach-Object { $_.url } | Where-Object { $_ -match 'expand=settings' }).Count | Should -Be 0
        }

        It 'keeps both tables and drops only the match when a policy cannot be read' -ForEach @(
            @{ Reply = [pscustomobject]@{ id = '22222222-2222-2222-2222-222222222222'; status = 500; body = [pscustomobject]@{ error = [pscustomobject]@{ message = 'Graph down' } } }; Message = 'Graph down' }
            # an empty set of settings would read as "sets nothing", so a reply without them is not an answer
            @{ Reply = [pscustomobject]@{ id = '22222222-2222-2222-2222-222222222222'; status = 200; body = [pscustomobject]@{ id = 'x' } }; Message = 'without its settings' }
        ) {
            $script:bulkResponses["settings:$other"] = $Reply

            $response = Invoke-ListIntunePolicyFailures -Request (New-Request $one) -TriggerMetadata $null

            $response.StatusCode | Should -Be ([System.Net.HttpStatusCode]::MultiStatus)
            $response.Body.Results.errors.match | Should -Match $Message
            @($response.Body.Results.settings).settingName | Should -Be @('Firewall', 'Broken')
            $response.Body.Results.settings[0].conflictingPolicies | Should -BeNullOrEmpty
            @($response.Body.Results.policies).Count | Should -Be 3
            $response.Body.Results.policies[0].setsFailingSetting | Should -BeNullOrEmpty
        }

        It 'shows one table when the other fails' {
            $script:reports['getConfigurationPoliciesReportForDevice'] = { throw }

            $response = Invoke-ListIntunePolicyFailures -Request (New-Request $one) -TriggerMetadata $null

            $response.StatusCode | Should -Be ([System.Net.HttpStatusCode]::MultiStatus)
            $response.Body.Results.errors.policies | Should -Match 'report down'
            $response.Body.Results.policies | Should -BeNullOrEmpty
            @($response.Body.Results.settings).settingName | Should -Be @('Firewall', 'Broken')
        }

        It 'leaves the match unknown when Intune does not identify a conflicting setting' {
            $script:reports['getConfigurationSettingsReport'][$other] = @([pscustomobject]@{ SettingName = 'Logging'; SettingStatus = 6; ErrorCode = 0; ItemId = $null })

            $response = Invoke-ListIntunePolicyFailures -Request (New-Request $one) -TriggerMetadata $null

            $response.Body.Results.errors.match | Should -Match "did not identify the setting 'Logging'"
            $response.Body.Results.policies[0].setsFailingSetting | Should -BeNullOrEmpty
            $response.Body.Results.settings[0].conflictingPolicies | Should -BeNullOrEmpty
        }

        It 'fails the policy table when a policy cannot be confirmed as deleted or not' {
            $script:bulkResponses.Remove($gone)

            $response = Invoke-ListIntunePolicyFailures -Request (New-Request $one) -TriggerMetadata $null

            $response.StatusCode | Should -Be ([System.Net.HttpStatusCode]::MultiStatus)
            $response.Body.Results.errors.policies | Should -Match 'did not answer'
            $response.Body.Results.policies | Should -BeNullOrEmpty
        }

        It 'does not call a policy deleted on a refused lookup alone' {
            # the list lacks the policy, but Intune answers it by id: still there
            $script:bulkResponses[$gone] = [pscustomobject]@{ id = $gone; status = 200; body = [pscustomobject]@{ id = $gone; settings = @() } }

            $response = Invoke-ListIntunePolicyFailures -Request (New-Request $one) -TriggerMetadata $null

            @($response.Body.Results.policies).deleted | Should -Be @($false, $false, $false)
        }

        It 'fails the policy table when a conflict names no policy or one that cannot be looked up' -ForEach @(
            @{ Id = $null; Message = 'did not say which policy' }
            @{ Id = "x') or ('1' eq '1"; Message = 'cannot be looked up' }
        ) {
            $script:reports['getConfigurationPoliciesReportForDevice'] = @(
                [pscustomobject]@{ PolicyId = $Id; PolicyName = 'Nameless'; PolicyBaseTypeName = 'DeviceManagementConfigurationPolicy'; UnifiedPolicyType = 'SettingsCatalog'; ReportStatus = 'Conflict'; UserId = $user }
            )

            $response = Invoke-ListIntunePolicyFailures -Request (New-Request $one) -TriggerMetadata $null

            $response.Body.Results.errors.policies | Should -Match $Message
            $response.Body.Results.policies | Should -BeNullOrEmpty
            $bulkRequests.Count | Should -Be 0
        }

        It 'leaves the match unknown when a policy comes back with settings that cannot be read' -ForEach @(
            @{ Settings = $null; Message = 'without its settings' }
            @{ Settings = @([pscustomobject]@{ id = '0' }); Message = 'without its content' }
            @{ Settings = @([pscustomobject]@{ settingInstance = [pscustomobject]@{ simpleSettingValue = 1 } }); Message = 'without its definition id' }
        ) {
            $script:bulkResponses["settings:$other"] = [pscustomobject]@{ id = $other; status = 200; body = [pscustomobject]@{ id = $other; settings = $Settings } }

            $response = Invoke-ListIntunePolicyFailures -Request (New-Request $one) -TriggerMetadata $null

            $response.Body.Results.errors.match | Should -Match $Message
            $response.Body.Results.settings[0].conflictingPolicies | Should -BeNullOrEmpty
            $response.Body.Results.policies[0].setsFailingSetting | Should -BeNullOrEmpty
        }

        It 'leaves the match unknown for an unidentified conflicting setting even with no other policy to compare' {
            $script:reports['getConfigurationPoliciesReportForDevice'] = @()
            $script:reports['getConfigurationSettingsReport'][$policy] = @([pscustomobject]@{ SettingName = 'Firewall'; SettingStatus = 6; ErrorCode = 0; ItemId = $null })

            $response = Invoke-ListIntunePolicyFailures -Request (New-Request $one) -TriggerMetadata $null

            $response.Body.Results.errors.match | Should -Match 'did not identify'
            $response.Body.Results.settings[0].conflictingPolicies | Should -BeNullOrEmpty
        }

        It 'fails outright when neither table loads' {
            $script:reports['getConfigurationPoliciesReportForDevice'] = { throw }
            $script:reports['getConfigurationSettingsReport'] = { throw }

            $response = Invoke-ListIntunePolicyFailures -Request (New-Request $one) -TriggerMetadata $null

            $response.StatusCode | Should -Be ([System.Net.HttpStatusCode]::InternalServerError)
            $response.Body.Results | Should -BeOfType [string]
            $response.Body.Results | Should -Match 'report down'
        }
    }
}
