# Pester tests for Invoke-CustomDataSync mapping selection and change detection
BeforeAll {
    $RepoRoot = Split-Path -Parent (Split-Path -Parent (Split-Path -Parent $PSCommandPath))
    $FunctionPath = Get-ChildItem -Path (Join-Path $RepoRoot 'Modules') -Recurse -Filter 'Invoke-CustomDataSync.ps1' -File |
        Select-Object -First 1 -ExpandProperty FullName
    if (-not $FunctionPath) { throw 'Could not locate Invoke-CustomDataSync.ps1 under Modules/' }

    function Get-CIPPTable { param($TableName) @{ TableName = $TableName } }
    function Get-CIPPAzDataTableEntity { param($TableName) }
    function Get-CippExtensionReportingData { param($TenantFilter, [switch]$IncludeMailboxes) }
    function New-GraphGetRequest { param($uri, $tenantid) }
    function New-GraphBulkRequest { param($tenantid, $Requests) }
    function Get-TenantGroups { param($GroupId) }
    function Get-Tenants { param([switch]$IncludeErrors) }
    function Write-LogMessage { param($headers, $API, $tenant, $message, $Sev, $LogData) }
    function Get-CippException { param($Exception) @{ NormalizedError = $Exception.Exception.Message } }
    # Real group expansion, its own dependencies are stubbed above.
    . (Get-ChildItem -Path (Join-Path $RepoRoot 'Modules') -Recurse -Filter 'Expand-CIPPTenantGroups.ps1' -File | Select-Object -First 1 -ExpandProperty FullName)

    . $FunctionPath

    function Get-TestMapping {
        param(
            $TenantFilter = @(@{ value = 'a.test'; label = 'A'; type = 'Tenant' }),
            $Dataset = 'Mailboxes',
            $DatasetConfig = @{ type = 'object'; sourceMatchProperty = 'ExternalDirectoryObjectId'; destinationMatchProperty = 'id'; storeAs = 'value' },
            $SyncProperty = 'DisplayName',
            $Attribute = 'extension_app_mailboxName'
        )
        [pscustomobject]@{ JSON = (@{
                    sourceType            = @{ value = 'extensionSync' }
                    directoryObjectType   = @{ value = 'user' }
                    extensionSyncDataset  = @{ value = $Dataset; addedFields = $DatasetConfig }
                    extensionSyncProperty = @{ value = $SyncProperty }
                    customDataAttribute   = @{ value = $Attribute }
                    tenantFilter          = $TenantFilter
                } | ConvertTo-Json -Depth 5) }
    }
}

Describe 'Invoke-CustomDataSync' {
    Context 'mapping selection' {
        It 'syncs a mapping scoped to a tenant group that contains the tenant' {
            Mock Get-Tenants { @([pscustomobject]@{ customerId = 'cid-a'; defaultDomainName = 'a.test'; displayName = 'A' }) }
            Mock Get-TenantGroups { [pscustomobject]@{ members = @([pscustomobject]@{ customerId = 'cid-a' }) } }
            Mock Get-CIPPAzDataTableEntity { Get-TestMapping -TenantFilter @(@{ value = 'group-1'; label = 'Group 1'; type = 'Group' }) }
            Mock Get-CippExtensionReportingData { @{} }
            Mock New-GraphGetRequest { @() }

            Invoke-CustomDataSync -TenantFilter 'a.test' -InformationAction SilentlyContinue 3>$null

            Should -Invoke Get-CippExtensionReportingData -Times 1 -ParameterFilter { $TenantFilter -eq 'a.test' }
        }

        It 'skips a group mapping that does not contain the tenant' {
            Mock Get-Tenants { @([pscustomobject]@{ customerId = 'cid-a'; defaultDomainName = 'a.test'; displayName = 'A' }) }
            Mock Get-TenantGroups { [pscustomobject]@{ members = @([pscustomobject]@{ customerId = 'cid-other' }) } }
            Mock Get-CIPPAzDataTableEntity { Get-TestMapping -TenantFilter @(@{ value = 'group-1'; label = 'Group 1'; type = 'Group' }) }
            Mock Get-CippExtensionReportingData { @{} }

            Invoke-CustomDataSync -TenantFilter 'a.test' -InformationAction SilentlyContinue 3>$null

            Should -Invoke Get-CippExtensionReportingData -Times 0
        }

        It 'syncs a tenant mapping without reading the tenant list' {
            Mock Get-Tenants { }
            Mock Get-CIPPAzDataTableEntity { Get-TestMapping }
            Mock Get-CippExtensionReportingData { @{} }
            Mock New-GraphGetRequest { @() }

            Invoke-CustomDataSync -TenantFilter 'a.test' -InformationAction SilentlyContinue 3>$null

            Should -Invoke Get-CippExtensionReportingData -Times 1 -ParameterFilter { $TenantFilter -eq 'a.test' }
            Should -Invoke Get-Tenants -Times 0
        }

        It 'selects the mapped attributes on the user query' {
            Mock Get-CIPPAzDataTableEntity { Get-TestMapping -Attribute 'cippext_abc.siteName' }
            Mock Get-CippExtensionReportingData { @{} }
            Mock New-GraphGetRequest { @() }

            Invoke-CustomDataSync -TenantFilter 'a.test' -InformationAction SilentlyContinue 3>$null

            Should -Invoke New-GraphGetRequest -Times 1 -ParameterFilter { $uri -match '\$select=[^&]*cippext_abc(,|&)' -and $tenantid -eq 'a.test' }
        }
    }

    Context 'change detection' {
        BeforeEach {
            $script:SentRequests = $null
            Mock New-GraphBulkRequest {
                $script:SentRequests = @($Requests)
                foreach ($Request in $Requests) { @{ id = $Request.id; status = 204 } }
            }
        }

        It 'does not write a user whose value already matches' {
            Mock Get-CIPPAzDataTableEntity { Get-TestMapping }
            Mock Get-CippExtensionReportingData { @{ Mailboxes = @([pscustomobject]@{ ExternalDirectoryObjectId = 'u1'; DisplayName = 'Alice' }) } }
            Mock New-GraphGetRequest { @([pscustomobject]@{ id = 'u1'; extension_app_mailboxName = 'Alice' }) }

            Invoke-CustomDataSync -TenantFilter 'a.test' -InformationAction SilentlyContinue 3>$null

            Should -Invoke New-GraphBulkRequest -Times 0
        }

        It 'writes only the users whose value differs or is not set' {
            Mock Get-CIPPAzDataTableEntity { Get-TestMapping }
            Mock Get-CippExtensionReportingData {
                @{ Mailboxes = @(
                        [pscustomobject]@{ ExternalDirectoryObjectId = 'u1'; DisplayName = 'Alice' }
                        [pscustomobject]@{ ExternalDirectoryObjectId = 'u2'; DisplayName = 'Bob Renamed' }
                        [pscustomobject]@{ ExternalDirectoryObjectId = 'u3'; DisplayName = 'Carol' }
                    ) }
            }
            Mock New-GraphGetRequest {
                @(
                    [pscustomobject]@{ id = 'u1'; extension_app_mailboxName = 'Alice' }
                    [pscustomobject]@{ id = 'u2'; extension_app_mailboxName = 'Bob' }
                    [pscustomobject]@{ id = 'u3' }
                )
            }

            Invoke-CustomDataSync -TenantFilter 'a.test' -InformationAction SilentlyContinue 3>$null

            $script:SentRequests.id | Sort-Object | Should -Be @('u2', 'u3')
            ($script:SentRequests | Where-Object id -EQ 'u2').body.extension_app_mailboxName | Should -Be 'Bob Renamed'
        }

        It 'treats a case-only change as a change' {
            Mock Get-CIPPAzDataTableEntity { Get-TestMapping }
            Mock Get-CippExtensionReportingData { @{ Mailboxes = @([pscustomobject]@{ ExternalDirectoryObjectId = 'u1'; DisplayName = 'alice' }) } }
            Mock New-GraphGetRequest { @([pscustomobject]@{ id = 'u1'; extension_app_mailboxName = 'Alice' }) }

            Invoke-CustomDataSync -TenantFilter 'a.test' -InformationAction SilentlyContinue 3>$null

            Should -Invoke New-GraphBulkRequest -Times 1
        }

        It 'sends only the attributes that changed when a user has several mappings' {
            Mock Get-CIPPAzDataTableEntity {
                Get-TestMapping -SyncProperty 'DisplayName' -Attribute 'extension_app_mailboxName'
                Get-TestMapping -SyncProperty 'PrimarySmtpAddress' -Attribute 'extension_app_mailboxAddress'
            }
            Mock Get-CippExtensionReportingData { @{ Mailboxes = @([pscustomobject]@{ ExternalDirectoryObjectId = 'u1'; DisplayName = 'Alice'; PrimarySmtpAddress = 'alice@new.test' }) } }
            Mock New-GraphGetRequest { @([pscustomobject]@{ id = 'u1'; extension_app_mailboxName = 'Alice'; extension_app_mailboxAddress = 'alice@old.test' }) }

            Invoke-CustomDataSync -TenantFilter 'a.test' -InformationAction SilentlyContinue 3>$null

            $script:SentRequests.Count | Should -Be 1
            @($script:SentRequests[0].body.Keys) | Should -Be @('extension_app_mailboxAddress')
        }

        It 'compares numbers, booleans and dates by value, not by type' {
            Mock Get-CIPPAzDataTableEntity {
                Get-TestMapping -SyncProperty 'Size' -Attribute 'extension_app_size'
                Get-TestMapping -SyncProperty 'Hidden' -Attribute 'extension_app_hidden'
                Get-TestMapping -SyncProperty 'Created' -Attribute 'extension_app_created'
            }
            Mock Get-CippExtensionReportingData { @{ Mailboxes = @([pscustomobject]@{ ExternalDirectoryObjectId = 'u1'; Size = '42'; Hidden = $true; Created = '2026-12-17T08:30:00Z' }) } }
            Mock New-GraphGetRequest {
                @([pscustomobject]@{ id = 'u1'; extension_app_size = [int64]42; extension_app_hidden = $true; extension_app_created = [datetime]::new(2026, 12, 17, 8, 30, 0, [System.DateTimeKind]::Utc) })
            }

            Invoke-CustomDataSync -TenantFilter 'a.test' -InformationAction SilentlyContinue 3>$null

            Should -Invoke New-GraphBulkRequest -Times 0
        }

        It 'resends the whole schema extension object when one of its properties changed' {
            Mock Get-CIPPAzDataTableEntity {
                Get-TestMapping -SyncProperty 'DisplayName' -Attribute 'cippext_abc.name'
                Get-TestMapping -SyncProperty 'Office' -Attribute 'cippext_abc.office'
            }
            Mock Get-CippExtensionReportingData { @{ Mailboxes = @([pscustomobject]@{ ExternalDirectoryObjectId = 'u1'; DisplayName = 'Alice'; Office = 'Amsterdam' }) } }
            Mock New-GraphGetRequest { @([pscustomobject]@{ id = 'u1'; cippext_abc = [pscustomobject]@{ name = 'Alice'; office = 'Rotterdam' } }) }

            Invoke-CustomDataSync -TenantFilter 'a.test' -InformationAction SilentlyContinue 3>$null

            $Body = $script:SentRequests[0].body.cippext_abc
            $Body.name | Should -Be 'Alice'
            $Body.office | Should -Be 'Amsterdam'
        }

        It 'does not write a schema extension whose properties all match' {
            Mock Get-CIPPAzDataTableEntity { Get-TestMapping -SyncProperty 'DisplayName' -Attribute 'cippext_abc.name' }
            Mock Get-CippExtensionReportingData { @{ Mailboxes = @([pscustomobject]@{ ExternalDirectoryObjectId = 'u1'; DisplayName = 'Alice' }) } }
            Mock New-GraphGetRequest { @([pscustomobject]@{ id = 'u1'; cippext_abc = [pscustomobject]@{ name = 'Alice' } }) }

            Invoke-CustomDataSync -TenantFilter 'a.test' -InformationAction SilentlyContinue 3>$null

            Should -Invoke New-GraphBulkRequest -Times 0
        }

        Context 'multi-value attributes' {
            BeforeEach {
                Mock Get-CIPPAzDataTableEntity {
                    Get-TestMapping -Dataset 'MailboxPermissions' -SyncProperty $null -Attribute 'extension_app_permissions' -DatasetConfig @{
                        type = 'array'; sourceMatchProperty = 'Identity'; destinationMatchProperty = @('id', 'mailNickname'); storeAs = 'json'; select = 'User,AccessRights'
                    }
                }
                Mock Get-CippExtensionReportingData {
                    @{ MailboxPermissions = @(
                            [pscustomobject]@{ Identity = 'alice'; User = 'bob@a.test'; AccessRights = @('FullAccess'); Extra = 'ignored' }
                            [pscustomobject]@{ Identity = 'alice'; User = 'carol@a.test'; AccessRights = @('ReadPermission'); Extra = 'ignored' }
                        ) }
                }
            }

            It 'does not write when the stored entries match in a different order' {
                Mock New-GraphGetRequest {
                    @([pscustomobject]@{ id = 'u1'; mailNickname = 'alice'; extension_app_permissions = @(
                                '{"User":"carol@a.test","AccessRights":["ReadPermission"]}'
                                '{"User":"bob@a.test","AccessRights":["FullAccess"]}'
                            ) })
                }

                Invoke-CustomDataSync -TenantFilter 'a.test' -InformationAction SilentlyContinue 3>$null

                Should -Invoke New-GraphBulkRequest -Times 0
            }

            It 'writes the full list when an entry was added' {
                Mock New-GraphGetRequest {
                    @([pscustomobject]@{ id = 'u1'; mailNickname = 'alice'; extension_app_permissions = @('{"User":"bob@a.test","AccessRights":["FullAccess"]}') })
                }

                Invoke-CustomDataSync -TenantFilter 'a.test' -InformationAction SilentlyContinue 3>$null

                $Sent = @($script:SentRequests[0].body.extension_app_permissions)
                $Sent.Count | Should -Be 2
                $Sent | Should -Contain '{"User":"carol@a.test","AccessRights":["ReadPermission"]}'
            }
        }

        It 'logs the number of updated and unchanged users' {
            Mock Write-LogMessage { }
            Mock Get-CIPPAzDataTableEntity { Get-TestMapping }
            Mock Get-CippExtensionReportingData {
                @{ Mailboxes = @(
                        [pscustomobject]@{ ExternalDirectoryObjectId = 'u1'; DisplayName = 'Alice' }
                        [pscustomobject]@{ ExternalDirectoryObjectId = 'u2'; DisplayName = 'Bob' }
                    ) }
            }
            Mock New-GraphGetRequest { @([pscustomobject]@{ id = 'u1'; extension_app_mailboxName = 'Alice' }, [pscustomobject]@{ id = 'u2' }) }

            Invoke-CustomDataSync -TenantFilter 'a.test' -InformationAction SilentlyContinue 3>$null

            Should -Invoke Write-LogMessage -Times 1 -ParameterFilter { $Sev -eq 'Info' -and $message -match 'updated 1 user.*1 user\(s\) were already up to date' }
        }

        It 'logs at most five failed responses' {
            Mock Write-LogMessage { }
            Mock Get-CIPPAzDataTableEntity { Get-TestMapping }
            Mock Get-CippExtensionReportingData { @{ Mailboxes = @(foreach ($i in 1..8) { [pscustomobject]@{ ExternalDirectoryObjectId = "u$i"; DisplayName = "New $i" } }) } }
            Mock New-GraphGetRequest { @(foreach ($i in 1..8) { [pscustomobject]@{ id = "u$i"; extension_app_mailboxName = "Old $i" } }) }
            Mock New-GraphBulkRequest { foreach ($Request in $Requests) { @{ id = $Request.id; status = 400 } } }

            Invoke-CustomDataSync -TenantFilter 'a.test' -InformationAction SilentlyContinue 3>$null

            Should -Invoke Write-LogMessage -Times 1 -ParameterFilter { $Sev -eq 'Warning' -and @($LogData).Count -eq 5 -and $message -match '8 failed' }
        }
    }

    Context 'failure handling' {
        It 'skips a mapping whose attribute name cannot be selected and keeps the others' {
            Mock Get-CIPPAzDataTableEntity {
                Get-TestMapping -Attribute 'bad name&$filter=x'
                Get-TestMapping -Attribute 'extension_app_mailboxName'
            }
            Mock Get-CippExtensionReportingData { @{} }
            Mock New-GraphGetRequest { @() }

            Invoke-CustomDataSync -TenantFilter 'a.test' -InformationAction SilentlyContinue 3>$null

            Should -Invoke New-GraphGetRequest -Times 1 -ParameterFilter { $uri -match 'extension_app_mailboxName' -and $uri -notmatch 'bad' }
        }

        It 'logs an error and stops when the users read fails' {
            Mock Write-LogMessage { }
            Mock Get-CIPPAzDataTableEntity { Get-TestMapping }
            Mock Get-CippExtensionReportingData { @{ Mailboxes = @([pscustomobject]@{ ExternalDirectoryObjectId = 'u1'; DisplayName = 'Alice' }) } }
            Mock New-GraphGetRequest { throw 'Property extension_app_mailboxName does not exist' }
            Mock New-GraphBulkRequest { }

            { Invoke-CustomDataSync -TenantFilter 'a.test' -InformationAction SilentlyContinue 3>$null } | Should -Throw
            Should -Invoke Write-LogMessage -Times 1 -ParameterFilter { $Sev -eq 'Error' -and $API -eq 'CustomDataSync' }
            Should -Invoke New-GraphBulkRequest -Times 0
        }
    }
}
