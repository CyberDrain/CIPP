# Pester tests for the membership handling in Invoke-EditGroup.
#
# This is the Groups page (and the "Add to Group" user action, which posts a different shape into
# the same endpoint). It carries yet another copy of the Exchange-vs-Graph routing decision, taken
# from the group type the form supplied - $UserObj.groupId.addedFields.groupType, falling back to
# $UserObj.groupType.
#
# Worth knowing while reading these: adds and removes use different Graph verbs. An add is a POST
# to /members/$ref with @odata.id, a remove is a DELETE of the member's $ref. Owners on an
# Exchange group are not a membership at all - they are rewritten wholesale via the ManagedBy
# property of Set-DistributionGroup, so a remove has to be expressed as "the list without them".

BeforeAll {
    $RepoRoot = Split-Path -Parent (Split-Path -Parent (Split-Path -Parent $PSCommandPath))
    $FunctionPath = Join-Path $RepoRoot 'Modules/CIPPHTTP/Public/Entrypoints/HTTP Functions/Identity/Administration/Groups/Invoke-EditGroup.ps1'
    if (-not (Test-Path $FunctionPath)) { throw "Could not locate Invoke-EditGroup.ps1 at $FunctionPath" }

    class HttpResponseContext {
        [object]$StatusCode
        [object]$Body
    }
    $Accelerators = [PSObject].Assembly.GetType('System.Management.Automation.TypeAccelerators')
    if (-not ('HttpStatusCode' -as [type])) {
        $Accelerators::Add('HttpStatusCode', [System.Net.HttpStatusCode])
    }

    function New-GraphGetRequest { param($uri, $tenantid, $AsApp, $ComplexFilter, $Select) }
    function New-GraphPOSTRequest { param($uri, $tenantid, $type, $body, $AsApp) }
    function New-GraphBulkRequest { param($Requests, $tenantid, $scope, $asapp) }
    function New-ExoBulkRequest { param($tenantid, $cmdletArray, $useSystemMailbox) }
    function New-ExoRequest { param($tenantid, $cmdlet, $cmdParams, $Select, $Anchor, $UseSystemMailbox) }
    function Write-LogMessage { param($headers, $API, $tenant, $message, $Sev, $LogData) }
    function Get-NormalizedError { param($message) $message }
    function Get-CippException { param($Exception) @{ NormalizedError = "$Exception" } }
    function Set-CIPPGroupLicense { param($GroupId, $TenantFilter, $AddLicenses, $RemoveLicenses, $Headers, $APIName) }
    function Resolve-CIPPDirectoryId { param($Identity, $TenantFilter) }
    function Start-Sleep { param($Seconds) }

    # Real helper, not a stub: matching Exchange bulk results back to operations is exactly what
    # the reporting assertions below are checking.
    $ResolverPath = Get-ChildItem -Path (Join-Path $RepoRoot 'Modules') -Recurse -Filter 'Resolve-CippExoBulkResult.ps1' -File -ErrorAction SilentlyContinue |
        Select-Object -First 1 -ExpandProperty FullName
    if (-not $ResolverPath) { throw 'Could not locate Resolve-CippExoBulkResult.ps1 under Modules/' }
    . $ResolverPath

    # The resolver delegates error-text extraction to this pure helper; use the real one too.
    $ErrorTextPath = Get-ChildItem -Path (Join-Path $RepoRoot 'Modules') -Recurse -Filter 'Get-CippExoErrorText.ps1' -File -ErrorAction SilentlyContinue |
        Select-Object -First 1 -ExpandProperty FullName
    if (-not $ErrorTextPath) { throw 'Could not locate Get-CippExoErrorText.ps1 under Modules/' }
    . $ErrorTextPath

    . $FunctionPath

    # The Edit Group page posts the group as an autocomplete option carrying its type.
    # groupName rather than displayName: displayName also triggers the separate group-properties
    # edit, which would queue a Set-DistributionGroup ahead of the membership calls under test.
    function New-GroupRequest {
        param([string]$GroupType = 'Security', [hashtable]$Body = @{})
        $RequestBody = [pscustomobject]@{
            tenantFilter = 'contoso.com'
            groupName    = 'All Office'
            groupId      = [pscustomobject]@{
                value       = '12345678-1234-1234-1234-123456789012'
                label       = 'All Office'
                addedFields = [pscustomobject]@{ groupType = $GroupType }
            }
        }
        foreach ($Key in $Body.Keys) {
            $RequestBody | Add-Member -NotePropertyName $Key -NotePropertyValue $Body[$Key] -Force
        }
        [pscustomobject]@{
            Body    = $RequestBody
            Headers = @{}
            Params  = @{ CIPPEndpoint = 'EditGroup' }
        }
    }

    # A member as either form posts it: the page sends an option, the user action sends a UPN.
    function New-Member {
        param([string]$Upn, [string]$Value)
        [pscustomobject]@{
            label       = $Upn
            value       = $Value
            addedFields = [pscustomobject]@{ userPrincipalName = $Upn }
        }
    }

    # Stable id map for ManagedBy rewrite tests (EXO may return UPN or GUID; writes must be ids).
    function New-ResolvedOwner {
        param([string]$InputIdentity, [string]$Id, [string]$Upn)
        [pscustomobject]@{
            Input             = $InputIdentity
            Id                = $Id
            UserPrincipalName = $Upn
            DisplayName       = $null
            Mail              = $null
            MailNickname      = $null
            ODataType         = '#microsoft.graph.user'
            Type              = 'User'
            ExchangeIdentity  = $Upn ?? $Id
            Label             = $Upn ?? $Id
            Resolved          = $true
        }
    }
}

Describe 'Invoke-EditGroup - membership' {
    BeforeEach {
        Mock -CommandName Write-LogMessage -MockWith { }
        Mock -CommandName Start-Sleep -MockWith { }
        Mock -CommandName New-GraphGetRequest -MockWith {
            param($uri, $tenantid, $AsApp)
            if ($uri -like '*/groups/*' -and $uri -notlike '*/members/*') {
                [pscustomobject]@{ id = '12345678-1234-1234-1234-123456789012'; displayName = 'All Office' }
            } elseif ($uri -like '*/members/*/$ref') {
                # Verification succeeds by default
                [pscustomobject]@{ '@odata.id' = 'verified' }
            } else {
                [pscustomobject]@{ id = '12345678-1234-1234-1234-123456789012'; displayName = 'All Office' }
            }
        }
        Mock -CommandName New-GraphBulkRequest -MockWith { @() }
        Mock -CommandName New-ExoBulkRequest -MockWith { @() }
        Mock -CommandName New-ExoRequest -MockWith { @() }
        Mock -CommandName Set-CIPPGroupLicense -MockWith { }
        Mock -CommandName Resolve-CIPPDirectoryId -MockWith {
            param($Identity, $TenantFilter)
            $Map = @{
                'existing@contoso.com' = 'aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa'
                'boss@contoso.com'     = 'bbbbbbbb-bbbb-bbbb-bbbb-bbbbbbbbbbbb'
                'keep@contoso.com'     = 'cccccccc-cccc-cccc-cccc-cccccccccccc'
                'drop@contoso.com'     = 'dddddddd-dddd-dddd-dddd-dddddddddddd'
                'aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa'        = 'aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa'
                'bbbbbbbb-bbbb-bbbb-bbbb-bbbbbbbbbbbb'            = 'bbbbbbbb-bbbb-bbbb-bbbb-bbbbbbbbbbbb'
                'cccccccc-cccc-cccc-cccc-cccccccccccc'            = 'cccccccc-cccc-cccc-cccc-cccccccccccc'
                'dddddddd-dddd-dddd-dddd-dddddddddddd'            = 'dddddddd-dddd-dddd-dddd-dddddddddddd'
            }
            foreach ($raw in @($Identity)) {
                $id = $Map[$raw] ?? $raw
                $upn = if ($raw -match '@') { $raw } else {
                    ($Map.GetEnumerator() | Where-Object { $_.Value -eq $id -and $_.Key -match '@' } | Select-Object -First 1).Key
                }
                New-ResolvedOwner -InputIdentity $raw -Id $id -Upn $upn
            }
        }
    }

    Context 'Invalid Group ID' {
        It 'normalizes braced uppercase GUIDs to lowercase D-format' {
            Mock -CommandName New-GraphGetRequest -MockWith {
                param($uri)
                if ($uri -like '*/groups/*' -and $uri -notlike '*/members*') {
                    # Verify normalized lowercase D-format GUID in URL
                    $uri | Should -BeLike '*12345678-1234-1234-1234-123456789abc*'
                    $uri | Should -Not -BeLike '*{*}*'
                    $uri -cmatch '[A-F]' | Should -BeFalse  # Case-sensitive: no uppercase hex
                    [pscustomobject]@{ id = '12345678-1234-1234-1234-123456789abc'; displayName = 'Test Group' }
                } elseif ($uri -like '*/devices*') {
                    # Verify azureADDeviceId normalized to lowercase D-format
                    $uri | Should -BeLike "*deviceId='aaaaaaaa-bbbb-cccc-dddd-eeeeeeeeeeee'*"
                    $uri | Should -Not -BeLike '*{*}*'
                    $uri -cmatch '[A-F]' | Should -BeFalse  # Case-sensitive: no uppercase hex
                    [pscustomobject]@{ id = 'dddddddd-dddd-dddd-dddd-dddddddddddd' }
                } elseif ($uri -like '*/members/*') {
                    [pscustomobject]@{ id = 'dddddddd-dddd-dddd-dddd-dddddddddddd' }
                } else {
                    throw 'Unexpected URI'
                }
            }
            Mock -CommandName New-GraphBulkRequest -MockWith {
                param($Requests)
                # Verify bulk request uses lowercase D-format GUIDs
                $Requests[0].url | Should -BeLike '*12345678-1234-1234-1234-123456789abc*'
                $Requests[0].url | Should -Not -BeLike '*{*}*'
                $Requests[0].url -cmatch '[A-F]' | Should -BeFalse  # Case-sensitive: no uppercase hex
                $Requests[0].body.'@odata.id' | Should -BeLike '*dddddddd-dddd-dddd-dddd-dddddddddddd*'
                @([pscustomobject]@{ id = 'addDevice-dddddddd-dddd-dddd-dddd-dddddddddddd'; status = 204 })
            }

            $Request = [pscustomobject]@{
                Body    = [pscustomobject]@{
                    tenantFilter = 'contoso.com'
                    groupName    = 'Test Group'
                    groupId      = [pscustomobject]@{
                        value       = '{12345678-1234-1234-1234-123456789ABC}'  # Braced uppercase
                        label       = 'Test Group'
                        addedFields = [pscustomobject]@{ groupType = 'Security' }
                    }
                    AddDevice    = @([pscustomobject]@{
                            label       = 'Test Device'
                            value       = 'placeholder'
                            addedFields = @{ azureADDeviceId = '{AAAAAAAA-BBBB-CCCC-DDDD-EEEEEEEEEEEE}' }  # Braced uppercase
                        })
                }
                Query   = [pscustomobject]@{}
                Headers = @{ 'x-ms-client-principal' = $env:TESTUSER_HEADER }
            }

            $Response = Invoke-EditGroup -Request $Request

            $Response.StatusCode | Should -Be 200
            $Response.Body.Results | Should -Contain 'Success - Added device Test Device to Test Group group'
        }

        It 'rejects invalid group GUID and returns 400 without calling Graph' {
            Mock -CommandName New-GraphGetRequest -MockWith {
                throw 'Should not call Graph for invalid group GUID'
            }
            Mock -CommandName New-GraphBulkRequest -MockWith {
                throw 'Should not call Graph for invalid group GUID'
            }
            $Request = [pscustomobject]@{
                Body    = [pscustomobject]@{
                    tenantFilter = 'contoso.com'
                    groupName    = 'Invalid Group'
                    groupId      = [pscustomobject]@{
                        value       = 'not-a-guid'
                        label       = 'Invalid Group'
                        addedFields = [pscustomobject]@{ groupType = 'Security' }
                    }
                    AddMember    = @(New-Member -Upn 'user@contoso.com' -Value '87654321-4321-4321-4321-210987654321')
                }
                Query   = [pscustomobject]@{}
                Headers = @{ 'x-ms-client-principal' = $env:TESTUSER_HEADER }
            }

            $Response = Invoke-EditGroup -Request $Request

            $Response.StatusCode | Should -Be 400
            $Response.Body.Results | Should -Contain 'Error - Invalid group identifier: not-a-guid must be a valid GUID'
            Should -Invoke New-GraphGetRequest -Times 0 -Exactly
            Should -Invoke New-GraphBulkRequest -Times 0 -Exactly
        }
    }

    Context 'Adding members' {
        It 'POSTs to /members/$ref with @odata.id for a security group' {
            $Request = New-GroupRequest -GroupType 'Security' -Body @{
                AddMember = @(New-Member -Upn 'sseck@contoso.com' -Value '87654321-4321-4321-4321-210987654321')
            }

            $null = Invoke-EditGroup -Request $Request

            Should -Invoke New-GraphBulkRequest -Times 1 -Exactly -ParameterFilter {
                $Requests[0].method -eq 'POST' -and
                $Requests[0].url -eq 'groups/12345678-1234-1234-1234-123456789012/members/$ref' -and
                $Requests[0].body.'@odata.id' -eq 'https://graph.microsoft.com/v1.0/directoryObjects/87654321-4321-4321-4321-210987654321'
            }
            Should -Invoke New-ExoBulkRequest -Times 0 -Exactly
        }

        It 'uses Add-DistributionGroupMember for a <GroupType>' -ForEach @(
            @{ GroupType = 'Distribution List' }
            @{ GroupType = 'Mail-Enabled Security' }
        ) {
            $Request = New-GroupRequest -GroupType $GroupType -Body @{
                AddMember = @(New-Member -Upn 'sseck@contoso.com' -Value '87654321-4321-4321-4321-210987654321')
            }

            $null = Invoke-EditGroup -Request $Request

            Should -Invoke New-ExoBulkRequest -Times 1 -Exactly -ParameterFilter {
                $cmdletArray[0].CmdletInput.CmdletName -eq 'Add-DistributionGroupMember' -and
                $cmdletArray[0].CmdletInput.Parameters.Identity -eq '12345678-1234-1234-1234-123456789012' -and
                $cmdletArray[0].CmdletInput.Parameters.Member -eq 'sseck@contoso.com' -and
                $cmdletArray[0].CmdletInput.Parameters.BypassSecurityGroupManagerCheck -eq $true
            }
            Should -Invoke New-GraphBulkRequest -Times 0 -Exactly
        }

        It 'accepts UPN value for Distribution List add (no GUID validation)' {
            $Request = New-GroupRequest -GroupType 'Distribution List' -Body @{
                AddMember = @(New-Member -Upn 'newuser@contoso.com' -Value 'newuser@contoso.com')
            }

            $Response = Invoke-EditGroup -Request $Request

            Should -Invoke New-ExoBulkRequest -Times 1 -Exactly -ParameterFilter {
                $cmdletArray[0].CmdletInput.Parameters.Member -eq 'newuser@contoso.com'
            }
            $Response.Body.Results | Should -Not -Contain 'Error - Invalid member identifier*'
        }

        It 'batches several members into one bulk call' {
            $Request = New-GroupRequest -GroupType 'Security' -Body @{
                AddMember = @(
                    New-Member -Upn 'one@contoso.com' -Value '11111111-1111-1111-1111-111111111111'
                    New-Member -Upn 'two@contoso.com' -Value '22222222-2222-2222-2222-222222222222'
                )
            }

            $null = Invoke-EditGroup -Request $Request

            Should -Invoke New-GraphBulkRequest -Times 1 -Exactly -ParameterFilter { $Requests.Count -eq 2 }
        }

        It 'resolves a member given only as a UPN by the Add to Group user action' {
            # That action posts bare strings rather than autocomplete options.
            Mock -CommandName New-GraphGetRequest -MockWith { [pscustomobject]@{ id = '99999999-9999-9999-9999-999999999999' } } -ParameterFilter { $uri -like '*/users/*' }
            $Request = New-GroupRequest -GroupType 'Security' -Body @{ AddMember = @('sseck@contoso.com') }

            $null = Invoke-EditGroup -Request $Request

            Should -Invoke New-GraphBulkRequest -Times 1 -Exactly -ParameterFilter {
                $Requests[0].body.'@odata.id' -eq 'https://graph.microsoft.com/v1.0/directoryObjects/99999999-9999-9999-9999-999999999999'
            }
        }

        It 'reports success per member once the batch comes back clean and verification passes' {
            $Request = New-GroupRequest -GroupType 'Security' -Body @{
                AddMember = @(New-Member -Upn 'sseck@contoso.com' -Value '87654321-4321-4321-4321-210987654321')
            }
            Mock -CommandName New-GraphGetRequest -MockWith {
                param($uri, $tenantid, $AsApp)
                if ($uri -like '*/groups/*' -and $uri -notlike '*/members/*') {
                    [pscustomobject]@{ id = '12345678-1234-1234-1234-123456789012'; displayName = 'All Office' }
                } elseif ($uri -like '*/members/87654321-4321-4321-4321-210987654321*') {
                    # Direct lookup succeeds - return member object
                    [pscustomobject]@{ id = '87654321-4321-4321-4321-210987654321' }
                } else {
                    throw 'Unexpected URI'
                }
            }
            Mock -CommandName New-GraphBulkRequest -MockWith {
                @([pscustomobject]@{ id = 'addMember-sseck@contoso.com'; status = 204 })
            }

            $Response = Invoke-EditGroup -Request $Request

            $Response.Body.Results | Should -Contain 'Success - Added member sseck@contoso.com to All Office group'
        }

        It 'renders a structured Graph error as its message, not as a hashtable dump' {
            # Graph returns body.error as an object; passing it through whole showed the operator
            # "@{code=Request_BadRequest; message=...; innerError=}".
            $Request = New-GroupRequest -GroupType 'Security' -Body @{
                AddMember = @(New-Member -Upn 'sseck@contoso.com' -Value '87654321-4321-4321-4321-210987654321')
            }
            Mock -CommandName New-GraphBulkRequest -MockWith {
                @([pscustomobject]@{
                        id     = 'addMember-sseck@contoso.com'
                        status = 400
                        body   = [pscustomobject]@{
                            error = [pscustomobject]@{
                                code       = 'Request_BadRequest'
                                message    = 'The group must have at least one owner.'
                                innerError = [pscustomobject]@{}
                            }
                        }
                    })
            }

            $Response = Invoke-EditGroup -Request $Request

            $Response.Body.Results | Should -Contain 'Error - The group must have at least one owner.'
            "$($Response.Body.Results)" | Should -Not -BeLike '*Request_BadRequest*'
        }

        It 'reports the Graph error when a member add comes back non-2xx' {
            $Request = New-GroupRequest -GroupType 'Security' -Body @{
                AddMember = @(New-Member -Upn 'sseck@contoso.com' -Value '87654321-4321-4321-4321-210987654321')
            }
            Mock -CommandName New-GraphBulkRequest -MockWith {
                @([pscustomobject]@{
                        id     = 'addMember-sseck@contoso.com'
                        status = 400
                        body   = [pscustomobject]@{ error = 'Cannot Update a mail-enabled security groups and or distribution list.' }
                    })
            }

            $Response = Invoke-EditGroup -Request $Request

            $Response.Body.Results | Should -Contain 'Error - Cannot Update a mail-enabled security groups and or distribution list.'
        }

        It 'uses POST to /members/$ref for Microsoft 365 Unified groups' {
            # Bug fix for Freshdesk #3281229: PATCH with members@odata.bind reported success
            # but didn't actually add members to Team-backed Unified groups.
            Mock -CommandName New-GraphGetRequest -MockWith {
                [pscustomobject]@{
                    id             = '12345678-1234-1234-1234-123456789012'
                    displayName    = 'Project Team'
                    groupTypes     = @('Unified')
                    mailEnabled    = $true
                    securityEnabled = $false
                }
            } -ParameterFilter { $uri -like '*/groups/*' }
            $Request = New-GroupRequest -GroupType 'Microsoft 365' -Body @{
                AddMember = @(New-Member -Upn 'newuser@contoso.com' -Value '87654321-4321-4321-4321-210987654321')
            }

            $null = Invoke-EditGroup -Request $Request

            Should -Invoke New-GraphBulkRequest -Times 1 -Exactly -ParameterFilter {
                $Requests[0].method -eq 'POST' -and
                $Requests[0].url -eq 'groups/12345678-1234-1234-1234-123456789012/members/$ref' -and
                $Requests[0].body.'@odata.id' -eq 'https://graph.microsoft.com/v1.0/directoryObjects/87654321-4321-4321-4321-210987654321'
            }
            Should -Invoke New-ExoBulkRequest -Times 0 -Exactly
        }

        It 'reports error when POST to /members/$ref fails for Team-backed group' {
            # Verifies that actual failures are not masked as success.
            Mock -CommandName New-GraphGetRequest -MockWith {
                param($uri, $tenantid, $AsApp)
                if ($uri -like '*/groups/*' -and $uri -notlike '*/members/*') {
                    [pscustomobject]@{
                        id             = '12345678-1234-1234-1234-123456789012'
                        displayName    = 'Private Team'
                        groupTypes     = @('Unified')
                        mailEnabled    = $true
                        securityEnabled = $false
                    }
                } else {
                    throw 'Not Found'
                }
            }
            Mock -CommandName New-GraphBulkRequest -MockWith {
                @([pscustomobject]@{
                        id     = 'addMember-newuser@contoso.com'
                        status = 403
                        body   = [pscustomobject]@{
                            error = [pscustomobject]@{
                                code    = 'Forbidden'
                                message = 'Insufficient privileges to complete the operation.'
                            }
                        }
                    })
            }
            $Request = New-GroupRequest -GroupType 'Microsoft 365' -Body @{
                AddMember = @(New-Member -Upn 'newuser@contoso.com' -Value '87654321-4321-4321-4321-210987654321')
            }

            $Response = Invoke-EditGroup -Request $Request

            $Response.Body.Results | Should -Contain 'Error - Insufficient privileges to complete the operation.'
            $Response.Body.Results | Should -Not -BeLike '*Success*'
        }

        It 'reports error when bulk request returns nothing (empty response)' {
            # Bug: empty bulk response was treated as success on main branch.
            # This test fails on main (reports Success) but passes on the fix (reports Error).
            Mock -CommandName New-GraphGetRequest -MockWith {
                param($uri, $tenantid, $AsApp)
                if ($uri -like '*/groups/*' -and $uri -notlike '*/members/*') {
                    [pscustomobject]@{ id = '12345678-1234-1234-1234-123456789012'; displayName = 'Test Group' }
                } else {
                    throw 'Not Found'
                }
            }
            Mock -CommandName New-GraphBulkRequest -MockWith {
                @()  # Empty response - request was dropped or failed
            }
            $Request = New-GroupRequest -GroupType 'Security' -Body @{
                AddMember = @(New-Member -Upn 'user@contoso.com' -Value '87654321-4321-4321-4321-210987654321')
            }

            $Response = Invoke-EditGroup -Request $Request

            $Response.Body.Results | Should -Contain 'Error - No response received for operation: Added member user@contoso.com to All Office group'
            $Response.Body.Results | Should -Not -BeLike '*Success*'
        }

        It 'reports error when bulk response has mismatched id' {
            # Bug: id mismatch caused false success on main branch.
            Mock -CommandName New-GraphGetRequest -MockWith {
                param($uri, $tenantid, $AsApp)
                if ($uri -like '*/groups/*' -and $uri -notlike '*/members/*') {
                    [pscustomobject]@{ id = '12345678-1234-1234-1234-123456789012'; displayName = 'Test Group' }
                } else {
                    throw 'Not Found'
                }
            }
            Mock -CommandName New-GraphBulkRequest -MockWith {
                @([pscustomobject]@{
                        id     = 'wrong-id'  # Doesn't match "addMember-user@contoso.com"
                        status = 204
                    })
            }
            $Request = New-GroupRequest -GroupType 'Security' -Body @{
                AddMember = @(New-Member -Upn 'user@contoso.com' -Value '87654321-4321-4321-4321-210987654321')
            }

            $Response = Invoke-EditGroup -Request $Request

            $Response.Body.Results | Should -Contain 'Error - No response received for operation: Added member user@contoso.com to All Office group'
            $Response.Body.Results | Should -Not -BeLike '*Success*'
        }

        It 'reports error when API returns 2xx but verification shows member was not added' {
            # Bug: 2xx status was treated as success even when member wasn't actually added.
            # This reproduces the exact scenario from Freshdesk #3281229.
            Mock -CommandName New-GraphGetRequest -MockWith {
                param($uri, $tenantid, $AsApp, $ComplexFilter)
                if ($uri -like '*/groups/12345678-1234-1234-1234-123456789012' -and $uri -notlike '*/members*') {
                    [pscustomobject]@{
                        id             = '12345678-1234-1234-1234-123456789012'
                        displayName    = 'Private Team'
                        groupTypes     = @('Unified')
                        mailEnabled    = $true
                        securityEnabled = $false
                    }
                } elseif ($uri -like '*/members/*') {
                    # Direct lookup - member NOT found, throw 404
                    throw 'Response status code does not indicate success: 404 (Not Found)'
                } else {
                    throw 'Unexpected URI'
                }
            }
            Mock -CommandName New-GraphBulkRequest -MockWith {
                @([pscustomobject]@{
                        id     = 'addMember-newuser@contoso.com'
                        status = 204  # Success status
                    })
            }
            $Request = New-GroupRequest -GroupType 'Microsoft 365' -Body @{
                AddMember = @(New-Member -Upn 'newuser@contoso.com' -Value '87654321-4321-4321-4321-210987654321')
            }

            $Response = Invoke-EditGroup -Request $Request

            $Response.Body.Results | Should -BeLike '*Error*API accepted the request but the member was not found on read-back*'
            $Response.Body.Results | Should -Not -BeLike '*Success*'
        }

        It 'reports success when verification succeeds after a retry (replication delay)' {
            # Verifies that bounded retry works for replication delays.
            $VerifyAttempt = 0
            Mock -CommandName New-GraphGetRequest -MockWith {
                param($uri, $tenantid, $AsApp, $ComplexFilter)
                if ($uri -like '*/groups/12345678-1234-1234-1234-123456789012' -and $uri -notlike '*/members*') {
                    [pscustomobject]@{
                        id             = '12345678-1234-1234-1234-123456789012'
                        displayName    = 'Test Group'
                        groupTypes     = @('Unified')
                        mailEnabled    = $true
                        securityEnabled = $false
                    }
                } elseif ($uri -like '*/members/*') {
                    $script:VerifyAttempt++
                    if ($script:VerifyAttempt -lt 2) {
                        # First attempt - not found yet (replication delay)
                        throw 'Response status code does not indicate success: 404 (Not Found)'
                    } else {
                        # Second attempt succeeds - return member object
                        [pscustomobject]@{ id = '87654321-4321-4321-4321-210987654321' }
                    }
                } else {
                    throw 'Unexpected URI'
                }
            }
            Mock -CommandName New-GraphBulkRequest -MockWith {
                @([pscustomobject]@{
                        id     = 'addMember-user@contoso.com'
                        status = 204
                    })
            }
            $Request = New-GroupRequest -GroupType 'Microsoft 365' -Body @{
                AddMember = @(New-Member -Upn 'user@contoso.com' -Value '87654321-4321-4321-4321-210987654321')
            }

            $Response = Invoke-EditGroup -Request $Request

            $Response.Body.Results | Should -Contain 'Success - Added member user@contoso.com to All Office group'
            $Response.Body.Results | Should -Not -BeLike '*Error*'
            $script:VerifyAttempt | Should -BeGreaterThan 1
        }

        It 'surfaces exceptions thrown during member lookup instead of silently ignoring them' {
            # Bug: exceptions in the AddMembers loop were caught and only logged to Write-Warning.
            Mock -CommandName New-GraphGetRequest -MockWith {
                param($uri)
                if ($uri -like '*/groups/*' -and $uri -notlike '*/users/*') {
                    [pscustomobject]@{ id = '12345678-1234-1234-1234-123456789012'; displayName = 'Test Group' }
                } elseif ($uri -like '*/users/*') {
                    throw 'Graph API unavailable'
                } else {
                    throw 'Unexpected URI'
                }
            }
            $Request = New-GroupRequest -GroupType 'Security' -Body @{
                AddMember = @('unknown@contoso.com')  # UPN only, requires lookup
            }

            $Response = Invoke-EditGroup -Request $Request

            $Response.Body.Results | Should -BeLike '*Error*Graph API unavailable*'
            $Response.Body.Results | Should -Not -BeLike '*Success*'
        }

        It 'uses the documented Graph API members filter URL for verification' {
            Mock -CommandName New-GraphGetRequest -MockWith {
                param($uri, $tenantid, $AsApp, $ComplexFilter)
                if ($uri -like '*/groups/*' -and $uri -notlike '*/members*') {
                    [pscustomobject]@{ id = '12345678-1234-1234-1234-123456789012'; displayName = 'Test Group' }
                } elseif ($uri -like '*/members/87654321-4321-4321-4321-210987654321*') {
                    # Direct member lookup - verify URL format
                    $uri | Should -BeLike '*$select=id*'
                    $uri | Should -Not -BeLike '*$filter*'
                    $uri | Should -Not -BeLike '*$count*'
                    [pscustomobject]@{ id = '87654321-4321-4321-4321-210987654321' }
                } else {
                    throw 'Unexpected URI'
                }
            }
            Mock -CommandName New-GraphBulkRequest -MockWith {
                @([pscustomobject]@{ id = 'addMember-user@contoso.com'; status = 204 })
            }
            $Request = New-GroupRequest -GroupType 'Security' -Body @{
                AddMember = @(New-Member -Upn 'user@contoso.com' -Value '87654321-4321-4321-4321-210987654321')
            }

            $Response = Invoke-EditGroup -Request $Request

            $Response.Body.Results | Should -Contain 'Success - Added member user@contoso.com to All Office group'
        }

        It 'uses direct member lookup without ComplexFilter' {
            $script:DirectLookupCalled = $false
            Mock -CommandName New-GraphGetRequest -MockWith {
                param($uri, $tenantid, $AsApp, $ComplexFilter)
                if ($uri -like '*/groups/*' -and $uri -notlike '*/members*') {
                    [pscustomobject]@{ id = '12345678-1234-1234-1234-123456789012'; displayName = 'Test Group' }
                } elseif ($uri -like '*/members/87654321-4321-4321-4321-210987654321*') {
                    $script:DirectLookupCalled = $true
                    $ComplexFilter | Should -Be $false
                    [pscustomobject]@{ id = '87654321-4321-4321-4321-210987654321' }
                } else {
                    throw 'Unexpected URI'
                }
            }
            Mock -CommandName New-GraphBulkRequest -MockWith {
                @([pscustomobject]@{ id = 'addMember-user@contoso.com'; status = 204 })
            }
            $Request = New-GroupRequest -GroupType 'Security' -Body @{
                AddMember = @(New-Member -Upn 'user@contoso.com' -Value '87654321-4321-4321-4321-210987654321')
            }

            $Response = Invoke-EditGroup -Request $Request

            $script:DirectLookupCalled | Should -Be $true
        }

        It 'retries verification exactly 3 times and sleeps between attempts' {
            $script:VerifyAttempts = 0
            $script:SleepCalls = 0
            Mock -CommandName Start-Sleep -MockWith { $script:SleepCalls++ }
            Mock -CommandName New-GraphGetRequest -MockWith {
                param($uri, $tenantid, $AsApp, $ComplexFilter)
                if ($uri -like '*/groups/*' -and $uri -notlike '*/members*') {
                    [pscustomobject]@{ id = '12345678-1234-1234-1234-123456789012'; displayName = 'Test Group' }
                } elseif ($uri -like '*/members/*') {
                    $script:VerifyAttempts++
                    throw 'Response status code does not indicate success: 404 (Not Found)'
                } else {
                    throw 'Unexpected URI'
                }
            }
            Mock -CommandName New-GraphBulkRequest -MockWith {
                @([pscustomobject]@{ id = 'addMember-user@contoso.com'; status = 204 })
            }
            $Request = New-GroupRequest -GroupType 'Security' -Body @{
                AddMember = @(New-Member -Upn 'user@contoso.com' -Value '87654321-4321-4321-4321-210987654321')
            }

            $Response = Invoke-EditGroup -Request $Request

            $script:VerifyAttempts | Should -Be 3
            $script:SleepCalls | Should -Be 2  # Sleep between attempts, not before first
        }

        It 'reports partial failure across multiple members' {
            Mock -CommandName New-GraphGetRequest -MockWith {
                param($uri, $tenantid, $AsApp, $ComplexFilter)
                if ($uri -like '*/groups/*' -and $uri -notlike '*/members*') {
                    [pscustomobject]@{ id = '12345678-1234-1234-1234-123456789012'; displayName = 'Test Group' }
                } elseif ($uri -like '*/members/11111111-1111-1111-1111-111111111111*') {
                    [pscustomobject]@{ id = '11111111-1111-1111-1111-111111111111' }
                } elseif ($uri -like '*/members/22222222-2222-2222-2222-222222222222*') {
                    throw 'Response status code does not indicate success: 404 (Not Found)'
                } elseif ($uri -like '*/members/33333333-3333-3333-3333-333333333333*') {
                    [pscustomobject]@{ id = '33333333-3333-3333-3333-333333333333' }
                } else {
                    throw 'Unexpected URI'
                }
            }
            Mock -CommandName New-GraphBulkRequest -MockWith {
                @(
                    [pscustomobject]@{ id = 'addMember-one@contoso.com'; status = 204 }
                    [pscustomobject]@{ id = 'addMember-two@contoso.com'; status = 204 }
                    [pscustomobject]@{ id = 'addMember-three@contoso.com'; status = 204 }
                )
            }
            $Request = New-GroupRequest -GroupType 'Security' -Body @{
                AddMember = @(
                    New-Member -Upn 'one@contoso.com' -Value '11111111-1111-1111-1111-111111111111'
                    New-Member -Upn 'two@contoso.com' -Value '22222222-2222-2222-2222-222222222222'
                    New-Member -Upn 'three@contoso.com' -Value '33333333-3333-3333-3333-333333333333'
                )
            }

            $Response = Invoke-EditGroup -Request $Request

            $Response.Body.Results | Should -Contain 'Success - Added member one@contoso.com to All Office group'
            $Response.Body.Results | Where-Object { $_ -like '*Error*two@contoso.com*not found on read-back*' } | Should -HaveCount 1
            $Response.Body.Results | Should -Contain 'Success - Added member three@contoso.com to All Office group'
        }

        It 'treats 403 as could-not-verify warning (bare string exception)' {
            Mock -CommandName New-GraphGetRequest -MockWith {
                param($uri)
                if ($uri -like '*/groups/*' -and $uri -notlike '*/members*') {
                    [pscustomobject]@{ id = '12345678-1234-1234-1234-123456789012'; displayName = 'Test Group' }
                } elseif ($uri -like '*/members/*') {
                    throw 'Insufficient privileges to complete the operation.'
                } else {
                    throw 'Unexpected URI'
                }
            }
            Mock -CommandName New-GraphBulkRequest -MockWith {
                @([pscustomobject]@{ id = 'addMember-user@contoso.com'; status = 204 })
            }
            $Request = New-GroupRequest -GroupType 'Security' -Body @{
                AddMember = @(New-Member -Upn 'user@contoso.com' -Value '87654321-4321-4321-4321-210987654321')
            }

            $Response = Invoke-EditGroup -Request $Request

            $Response.Body.Results | Should -BeLike '*Warning*could not verify membership due to API unavailability*'
            $Response.Body.Results | Should -Not -BeLike '*Success*'
            $Response.Body.Results | Should -Not -BeLike '*Error*'
        }

        It 'treats 429 throttled as could-not-verify warning (bare string exception)' {
            Mock -CommandName New-GraphGetRequest -MockWith {
                param($uri)
                if ($uri -like '*/groups/*' -and $uri -notlike '*/members*') {
                    [pscustomobject]@{ id = '12345678-1234-1234-1234-123456789012'; displayName = 'Test Group' }
                } elseif ($uri -like '*/members/*') {
                    throw 'Too Many Requests'
                } else {
                    throw 'Unexpected URI'
                }
            }
            Mock -CommandName New-GraphBulkRequest -MockWith {
                @([pscustomobject]@{ id = 'addMember-user@contoso.com'; status = 204 })
            }
            $Request = New-GroupRequest -GroupType 'Security' -Body @{
                AddMember = @(New-Member -Upn 'user@contoso.com' -Value '87654321-4321-4321-4321-210987654321')
            }

            $Response = Invoke-EditGroup -Request $Request

            $Response.Body.Results | Should -BeLike '*Warning*could not verify membership due to API unavailability*'
            $Response.Body.Results | Should -Not -BeLike '*Success*'
            $Response.Body.Results | Should -Not -BeLike '*Error*'
        }

        It 'treats 503 Service Unavailable as could-not-verify warning (bare string exception)' {
            Mock -CommandName New-GraphGetRequest -MockWith {
                param($uri)
                if ($uri -like '*/groups/*' -and $uri -notlike '*/members*') {
                    [pscustomobject]@{ id = '12345678-1234-1234-1234-123456789012'; displayName = 'Test Group' }
                } elseif ($uri -like '*/members/*') {
                    throw 'Service Unavailable'
                } else {
                    throw 'Unexpected URI'
                }
            }
            Mock -CommandName New-GraphBulkRequest -MockWith {
                @([pscustomobject]@{ id = 'addMember-user@contoso.com'; status = 204 })
            }
            $Request = New-GroupRequest -GroupType 'Security' -Body @{
                AddMember = @(New-Member -Upn 'user@contoso.com' -Value '87654321-4321-4321-4321-210987654321')
            }

            $Response = Invoke-EditGroup -Request $Request

            $Response.Body.Results | Should -BeLike '*Warning*could not verify membership due to API unavailability*'
            $Response.Body.Results | Should -Not -BeLike '*Success*'
            $Response.Body.Results | Should -Not -BeLike '*Error*'
        }

        It 'treats 403 with 404 in request-id as Warning (not false-positive not-found), no retries' {
            Mock -CommandName New-GraphGetRequest -MockWith {
                param($uri)
                if ($uri -like '*/groups/*' -and $uri -notlike '*/members*') {
                    [pscustomobject]@{ id = '12345678-1234-1234-1234-123456789012'; displayName = 'Test Group' }
                } elseif ($uri -like '*/members/*') {
                    throw 'Insufficient privileges (request-id: 123404ab-4040-1234-1234-123456789abc)'
                } else {
                    throw 'Unexpected URI'
                }
            } -Verifiable
            Mock -CommandName New-GraphBulkRequest -MockWith {
                @([pscustomobject]@{ id = 'addMember-user@contoso.com'; status = 204 })
            }
            $Request = New-GroupRequest -GroupType 'Security' -Body @{
                AddMember = @(New-Member -Upn 'user@contoso.com' -Value '87654321-4321-4321-4321-210987654321')
            }

            $Response = Invoke-EditGroup -Request $Request

            $Response.Body.Results | Should -BeLike '*Warning*could not verify membership due to API unavailability*'
            $Response.Body.Results | Should -Not -BeLike '*Success*'
            $Response.Body.Results | Should -Not -BeLike '*Error*'
            # Verify only 1 GET call (no retries for could-not-verify)
            Should -Invoke -CommandName New-GraphGetRequest -Times 1 -Exactly -ParameterFilter { $uri -like '*/members/*' }
        }

        It 'treats not-found errors as retryable then Error after max attempts' {
            Mock -CommandName New-GraphGetRequest -MockWith {
                param($uri)
                if ($uri -like '*/groups/*' -and $uri -notlike '*/members*') {
                    [pscustomobject]@{ id = '12345678-1234-1234-1234-123456789012'; displayName = 'Test Group' }
                } elseif ($uri -like '*/members/*') {
                    throw "Resource '87654321-4321-4321-4321-210987654321' does not exist or one of its queried reference-property objects are not present."
                } else {
                    throw 'Unexpected URI'
                }
            }
            Mock -CommandName New-GraphBulkRequest -MockWith {
                @([pscustomobject]@{ id = 'addMember-user@contoso.com'; status = 204 })
            }
            $Request = New-GroupRequest -GroupType 'Security' -Body @{
                AddMember = @(New-Member -Upn 'user@contoso.com' -Value '87654321-4321-4321-4321-210987654321')
            }

            $Response = Invoke-EditGroup -Request $Request

            $Response.Body.Results | Where-Object { $_ -like '*Error*not found on read-back*' } | Should -HaveCount 1
            $Response.Body.Results | Should -Not -BeLike '*Success*'
            $Response.Body.Results | Should -Not -BeLike '*Warning*'
        }

        It 'treats 400 already-exists as Info, not Error' {
            Mock -CommandName New-GraphGetRequest -MockWith {
                param($uri, $tenantid, $AsApp, $ComplexFilter)
                if ($uri -like '*/groups/*' -and $uri -notlike '*/members*') {
                    [pscustomobject]@{ id = '12345678-1234-1234-1234-123456789012'; displayName = 'Test Group' }
                } else {
                    throw 'Unexpected URI'
                }
            }
            Mock -CommandName New-GraphBulkRequest -MockWith {
                @([pscustomobject]@{
                        id     = 'addMember-user@contoso.com'
                        status = 400
                        body   = [pscustomobject]@{
                            error = [pscustomobject]@{
                                message = 'One or more added object references already exist'
                            }
                        }
                    })
            }
            $Request = New-GroupRequest -GroupType 'Security' -Body @{
                AddMember = @(New-Member -Upn 'user@contoso.com' -Value '87654321-4321-4321-4321-210987654321')
            }

            $Response = Invoke-EditGroup -Request $Request

            $Response.Body.Results | Should -BeLike '*Info*already in group*'
            $Response.Body.Results | Should -Not -BeLike '*Error*'
        }

        It 'skips verification for remove operations' {
            $script:VerifyCalled = $false
            Mock -CommandName New-GraphGetRequest -MockWith {
                param($uri, $tenantid, $AsApp, $ComplexFilter)
                if ($uri -like '*/groups/*' -and $uri -notlike '*/members*') {
                    [pscustomobject]@{ id = '12345678-1234-1234-1234-123456789012'; displayName = 'Test Group' }
                } elseif ($uri -like '*/members/*') {
                    $script:VerifyCalled = $true
                    @()
                } else {
                    throw 'Unexpected URI'
                }
            }
            Mock -CommandName New-GraphBulkRequest -MockWith {
                @([pscustomobject]@{ id = 'removeMember-user@contoso.com'; status = 204 })
            }
            $Request = New-GroupRequest -GroupType 'Security' -Body @{
                RemoveMember = @(New-Member -Upn 'user@contoso.com' -Value '87654321-4321-4321-4321-210987654321')
            }

            $Response = Invoke-EditGroup -Request $Request

            $script:VerifyCalled | Should -Be $false
            $Response.Body.Results | Should -Contain 'Success - Removed member user@contoso.com from All Office group'
        }

        It 'skips verification for owner operations' {
            $script:VerifyCalled = $false
            Mock -CommandName New-GraphGetRequest -MockWith {
                param($uri, $tenantid, $AsApp, $ComplexFilter)
                if ($uri -like '*/groups/*' -and $uri -notlike '*/members*') {
                    [pscustomobject]@{ id = '12345678-1234-1234-1234-123456789012'; displayName = 'Test Group' }
                } elseif ($uri -like '*/members/*') {
                    $script:VerifyCalled = $true
                    @()
                } else {
                    throw 'Unexpected URI'
                }
            }
            Mock -CommandName New-GraphBulkRequest -MockWith {
                @([pscustomobject]@{ id = 'addOwner-owner@contoso.com'; status = 204 })
            }
            $Request = New-GroupRequest -GroupType 'Security' -Body @{
                AddOwner = @(New-Member -Upn 'owner@contoso.com' -Value '00000000-0000-0000-0000-000000000001')
            }

            $Response = Invoke-EditGroup -Request $Request

            $script:VerifyCalled | Should -Be $false
            $Response.Body.Results | Should -Contain 'Success - Added owner owner@contoso.com to All Office group'
        }

        It 'caps total verification time and reports remaining as warnings when budget exhausted' {
            # Mock Get-Date to simulate time passing
            $script:GetDateCallCount = 0
            Mock -CommandName Get-Date -MockWith {
                $script:GetDateCallCount++
                # First call: start time
                # Subsequent calls: simulate 71 seconds elapsed (exceeds 70s budget)
                if ($script:GetDateCallCount -eq 1) {
                    [datetime]'2026-01-01 12:00:00'
                } else {
                    [datetime]'2026-01-01 12:01:11'
                }
            }
            Mock -CommandName New-GraphGetRequest -MockWith {
                param($uri)
                if ($uri -like '*/groups/*' -and $uri -notlike '*/members/*') {
                    [pscustomobject]@{ id = '12345678-1234-1234-1234-123456789012'; displayName = 'Test Group' }
                } else {
                    throw 'Should not verify when budget exhausted'
                }
            }
            Mock -CommandName New-GraphBulkRequest -MockWith {
                @(
                    [pscustomobject]@{ id = 'addMember-user1@contoso.com'; status = 204 }
                    [pscustomobject]@{ id = 'addMember-user2@contoso.com'; status = 204 }
                )
            }
            $Request = New-GroupRequest -GroupType 'Security' -Body @{
                AddMember = @(
                    New-Member -Upn 'user1@contoso.com' -Value '11111111-1111-1111-1111-111111111111'
                    New-Member -Upn 'user2@contoso.com' -Value '22222222-2222-2222-2222-222222222222'
                )
            }

            $Response = Invoke-EditGroup -Request $Request

            $Response.Body.Results | Where-Object { $_ -like '*Warning*could not verify (time budget exhausted)*' } | Should -HaveCount 2
            Should -Invoke New-GraphGetRequest -Times 1 -Exactly -ParameterFilter { $uri -notlike '*/members/*' }
        }

        It 'calls Write-LogMessage exactly once per outcome' {
            $script:LogCalls = 0
            Mock -CommandName Write-LogMessage -MockWith { $script:LogCalls++ }
            Mock -CommandName New-GraphGetRequest -MockWith {
                param($uri, $tenantid, $AsApp, $ComplexFilter)
                if ($uri -like '*/groups/*' -and $uri -notlike '*/members*') {
                    [pscustomobject]@{ id = '12345678-1234-1234-1234-123456789012'; displayName = 'Test Group' }
                } elseif ($uri -like '*/members/*') {
                    [pscustomobject]@{ id = '87654321-4321-4321-4321-210987654321' }
                } else {
                    throw 'Unexpected URI'
                }
            }
            Mock -CommandName New-GraphBulkRequest -MockWith {
                @([pscustomobject]@{ id = 'addMember-user@contoso.com'; status = 204 })
            }
            $Request = New-GroupRequest -GroupType 'Security' -Body @{
                AddMember = @(New-Member -Upn 'user@contoso.com' -Value '87654321-4321-4321-4321-210987654321')
            }

            $Response = Invoke-EditGroup -Request $Request

            $script:LogCalls | Should -Be 1
        }

        It 'treats 400 "already exists" as Info when member is already in group' {
            Mock -CommandName New-GraphBulkRequest -MockWith {
                @([pscustomobject]@{
                        id     = 'addMember-existing@contoso.com'
                        status = 400
                        body   = @{
                            error = @{
                                message = 'One or more added object references already exist'
                            }
                        }
                    })
            }
            $Request = New-GroupRequest -GroupType 'Security' -Body @{
                AddMember = @(New-Member -Upn 'existing@contoso.com' -Value '87654321-4321-4321-4321-210987654321')
            }

            $Response = Invoke-EditGroup -Request $Request

            $Response.Body.Results | Should -Contain 'Info - Member is already in group: existing@contoso.com to All Office group'
            Should -Invoke Write-LogMessage -Times 1 -Exactly -ParameterFilter { $Sev -eq 'Info' }
        }

        It 'rejects invalid member GUID and reports error without Graph call' {
            Mock -CommandName New-GraphBulkRequest -MockWith {
                throw 'Should not call Graph for invalid GUID'
            }
            $Request = New-GroupRequest -GroupType 'Security' -Body @{
                AddMember = @(New-Member -Upn 'invalid-user' -Value 'not-a-guid')
            }

            $Response = Invoke-EditGroup -Request $Request

            $Response.Body.Results | Should -Contain 'Error - Invalid member identifier for invalid-user: must be a valid GUID for Graph API'
            Should -Invoke New-GraphBulkRequest -Times 0 -Exactly
        }

        It 'processes valid members after invalid GUID member' {
            Mock -CommandName New-GraphGetRequest -MockWith {
                param($uri)
                if ($uri -like '*/groups/*' -and $uri -notlike '*/members/*') {
                    [pscustomobject]@{ id = '12345678-1234-1234-1234-123456789012'; displayName = 'All Office' }
                } elseif ($uri -like '*/members/87654321-4321-4321-4321-210987654321*') {
                    [pscustomobject]@{ id = '87654321-4321-4321-4321-210987654321' }
                } else {
                    throw 'Unexpected URI'
                }
            }
            Mock -CommandName New-GraphBulkRequest -MockWith {
                @([pscustomobject]@{ id = 'addMember-valid@contoso.com'; status = 204 })
            }
            $Request = New-GroupRequest -GroupType 'Security' -Body @{
                AddMember = @(
                    New-Member -Upn 'invalid' -Value 'not-a-guid'
                    New-Member -Upn 'valid@contoso.com' -Value '87654321-4321-4321-4321-210987654321'
                )
            }

            $Response = Invoke-EditGroup -Request $Request

            $Response.Body.Results | Should -Contain 'Error - Invalid member identifier for invalid: must be a valid GUID for Graph API'
            $Response.Body.Results | Should -Contain 'Success - Added member valid@contoso.com to All Office group'
            Should -Invoke New-GraphBulkRequest -Times 1 -Exactly
        }
    }

    Context 'Removing members' {
        It 'DELETEs the member reference for a security group' {
            $Request = New-GroupRequest -GroupType 'Security' -Body @{
                RemoveMember = @(New-Member -Upn 'sseck@contoso.com' -Value '87654321-4321-4321-4321-210987654321')
            }

            $null = Invoke-EditGroup -Request $Request

            Should -Invoke New-GraphBulkRequest -Times 1 -Exactly -ParameterFilter {
                $Requests[0].method -eq 'DELETE' -and
                $Requests[0].url -eq 'groups/12345678-1234-1234-1234-123456789012/members/87654321-4321-4321-4321-210987654321/$ref'
            }
        }

        It 'uses Remove-DistributionGroupMember for a distribution list' {
            $Request = New-GroupRequest -GroupType 'Distribution List' -Body @{
                RemoveMember = @(New-Member -Upn 'sseck@contoso.com' -Value '87654321-4321-4321-4321-210987654321')
            }

            $null = Invoke-EditGroup -Request $Request

            Should -Invoke New-ExoBulkRequest -Times 1 -Exactly -ParameterFilter {
                $cmdletArray[0].CmdletInput.CmdletName -eq 'Remove-DistributionGroupMember' -and
                $cmdletArray[0].CmdletInput.Parameters.Member -eq 'sseck@contoso.com'
            }
        }

        It 'adds and removes in the same request' {
            $Request = New-GroupRequest -GroupType 'Security' -Body @{
                AddMember    = @(New-Member -Upn 'one@contoso.com' -Value '11111111-1111-1111-1111-111111111111')
                RemoveMember = @(New-Member -Upn 'two@contoso.com' -Value '22222222-2222-2222-2222-222222222222')
            }

            $null = Invoke-EditGroup -Request $Request

            Should -Invoke New-GraphBulkRequest -Times 1 -Exactly -ParameterFilter {
                $Requests.Count -eq 2 -and
                $Requests.method -contains 'POST' -and
                $Requests.method -contains 'DELETE'
            }
        }
    }

    Context 'Devices' {
        It 'refuses to add a device to a <GroupType> instead of sending a doomed request' -ForEach @(
            @{ GroupType = 'Distribution List' }
            @{ GroupType = 'Mail-Enabled Security' }
        ) {
            $Request = New-GroupRequest -GroupType $GroupType -Body @{
                AddDevice = @([pscustomobject]@{ label = 'LAPTOP-01'; value = '11111111-2222-3333-4444-555555555555' })
            }

            $Response = Invoke-EditGroup -Request $Request

            Should -Invoke New-GraphBulkRequest -Times 0 -Exactly
            $Response.Body.Results | Should -Contain "Error - Devices cannot be added to a $GroupType group"
        }

        It 'binds a device into a security group through Graph' {
            $Request = New-GroupRequest -GroupType 'Security' -Body @{
                AddDevice = @([pscustomobject]@{ label = 'LAPTOP-01'; value = '11111111-2222-3333-4444-555555555555' })
            }

            $null = Invoke-EditGroup -Request $Request

            Should -Invoke New-GraphBulkRequest -Times 1 -Exactly -ParameterFilter {
                $Requests[0].body.'@odata.id' -eq 'https://graph.microsoft.com/v1.0/directoryObjects/11111111-2222-3333-4444-555555555555'
            }
        }

        It 'rejects invalid device GUID and reports error without Graph call' {
            Mock -CommandName New-GraphBulkRequest -MockWith {
                throw 'Should not call Graph for invalid GUID'
            }
            $Request = New-GroupRequest -GroupType 'Security' -Body @{
                AddDevice = @([pscustomobject]@{ label = 'Invalid Device'; value = 'not-a-guid' })
            }

            $Response = Invoke-EditGroup -Request $Request

            $Response.Body.Results | Should -Contain 'Error - Invalid device identifier for Invalid Device: must be a valid GUID'
            Should -Invoke New-GraphBulkRequest -Times 0 -Exactly
        }

        It 'processes valid devices after invalid GUID device' {
            Mock -CommandName New-GraphGetRequest -MockWith {
                param($uri)
                if ($uri -like '*/groups/*' -and $uri -notlike '*/members/*') {
                    [pscustomobject]@{ id = '12345678-1234-1234-1234-123456789012'; displayName = 'All Office' }
                } elseif ($uri -like '*/members/11111111-2222-3333-4444-555555555555*') {
                    [pscustomobject]@{ id = '11111111-2222-3333-4444-555555555555' }
                } else {
                    throw 'Unexpected URI'
                }
            }
            Mock -CommandName New-GraphBulkRequest -MockWith {
                @([pscustomobject]@{ id = 'addDevice-11111111-2222-3333-4444-555555555555'; status = 204 })
            }
            $Request = New-GroupRequest -GroupType 'Security' -Body @{
                AddDevice = @(
                    [pscustomobject]@{ label = 'Invalid'; value = 'not-a-guid' }
                    [pscustomobject]@{ label = 'Valid'; value = '11111111-2222-3333-4444-555555555555' }
                )
            }

            $Response = Invoke-EditGroup -Request $Request

            $Response.Body.Results | Should -Contain 'Error - Invalid device identifier for Invalid: must be a valid GUID'
            $Response.Body.Results | Should -Contain 'Success - Added device Valid to All Office group'
            Should -Invoke New-GraphBulkRequest -Times 1 -Exactly
        }

        It 'reports invalid GUID error for non-GUID azureADDeviceId' {
            Mock -CommandName New-GraphBulkRequest -MockWith {
                throw 'Should not call Graph for invalid azureADDeviceId'
            }
            $Request = New-GroupRequest -GroupType 'Security' -Body @{
                AddDevice = @([pscustomobject]@{
                        label       = 'Device with bad azureADDeviceId'
                        value       = 'placeholder'
                        addedFields = @{ azureADDeviceId = 'not-a-guid-at-all' }
                    })
            }

            $Response = Invoke-EditGroup -Request $Request

            $Response.Body.Results | Should -Contain 'Error - Invalid Azure AD device identifier for Device with bad azureADDeviceId: must be a valid GUID'
            Should -Invoke New-GraphBulkRequest -Times 0 -Exactly
        }

        It 'reports not-found error when device lookup returns empty/null' {
            Mock -CommandName New-GraphGetRequest -MockWith {
                param($uri)
                if ($uri -like '*/groups/*' -and $uri -notlike '*/devices*') {
                    [pscustomobject]@{ id = '12345678-1234-1234-1234-123456789012'; displayName = 'Test Group' }
                } elseif ($uri -like '*/devices*') {
                    # Empty result - device not found
                    [pscustomobject]@{ id = $null }
                } else {
                    throw 'Unexpected URI'
                }
            }
            Mock -CommandName New-GraphBulkRequest -MockWith {
                throw 'Should not call Graph when device lookup returns null'
            }
            $Request = New-GroupRequest -GroupType 'Security' -Body @{
                AddDevice = @([pscustomobject]@{
                        label       = 'Missing Device'
                        value       = 'placeholder'
                        addedFields = @{ azureADDeviceId = 'aaaaaaaa-bbbb-cccc-dddd-eeeeeeeeeeee' }
                    })
            }

            $Response = Invoke-EditGroup -Request $Request

            $Response.Body.Results | Should -Contain 'Error - Device Missing Device not found in directory'
            Should -Invoke New-GraphBulkRequest -Times 0 -Exactly
        }
    }

    Context 'Owners' {
        It 'POSTs an owner reference for a security group' {
            $Request = New-GroupRequest -GroupType 'Security' -Body @{
                AddOwner = @(New-Member -Upn 'boss@contoso.com' -Value '00000000-0000-0000-0000-000000000001')
            }

            $null = Invoke-EditGroup -Request $Request

            Should -Invoke New-GraphBulkRequest -Times 1 -Exactly -ParameterFilter {
                $Requests[0].method -eq 'POST' -and $Requests[0].url -like '*/owners/*'
            }
        }

        It 'rewrites ManagedBy wholesale when adding an owner to a distribution list' {
            # Exchange has no owners collection to append to. ManagedBy is rewritten with Graph ids.
            Mock -CommandName New-ExoRequest -MockWith { [pscustomobject]@{ ManagedBy = @('existing@contoso.com') } }
            $Request = New-GroupRequest -GroupType 'Distribution List' -Body @{
                AddOwner = @(New-Member -Upn 'boss@contoso.com' -Value 'boss@contoso.com')
            }

            $null = Invoke-EditGroup -Request $Request

            Should -Invoke New-ExoBulkRequest -Times 1 -Exactly -ParameterFilter {
                $Set = $cmdletArray | Where-Object { $_.CmdletInput.CmdletName -eq 'Set-DistributionGroup' }
                $Set -and
                $Set.CmdletInput.Parameters.ManagedBy -contains 'aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa' -and
                $Set.CmdletInput.Parameters.ManagedBy -contains 'bbbbbbbb-bbbb-bbbb-bbbb-bbbbbbbbbbbb'
            }
        }

        It 'bypasses the security group manager check when rewriting ManagedBy' {
            # Without this the check applies to mail-enabled security groups and Exchange refuses
            # with "The executing user is not in the current organization", so the owner change
            # silently does nothing. Caught against a live tenant, not in review.
            Mock -CommandName New-ExoRequest -MockWith { [pscustomobject]@{ ManagedBy = @('existing@contoso.com') } }
            $Request = New-GroupRequest -GroupType 'Mail-Enabled Security' -Body @{
                AddOwner = @(New-Member -Upn 'boss@contoso.com' -Value 'boss@contoso.com')
            }

            $null = Invoke-EditGroup -Request $Request

            Should -Invoke New-ExoBulkRequest -Times 1 -Exactly -ParameterFilter {
                $Set = $cmdletArray | Where-Object { $_.CmdletInput.CmdletName -eq 'Set-DistributionGroup' }
                $Set -and $Set.CmdletInput.Parameters.BypassSecurityGroupManagerCheck -eq $true
            }
        }

        It 'drops a removed owner out of the rewritten ManagedBy list' {
            Mock -CommandName New-ExoRequest -MockWith { [pscustomobject]@{ ManagedBy = @('keep@contoso.com', 'drop@contoso.com') } }
            $Request = New-GroupRequest -GroupType 'Distribution List' -Body @{
                RemoveOwner = @(New-Member -Upn 'drop@contoso.com' -Value 'drop@contoso.com')
            }

            $null = Invoke-EditGroup -Request $Request

            Should -Invoke New-ExoBulkRequest -Times 1 -Exactly -ParameterFilter {
                $Set = $cmdletArray | Where-Object { $_.CmdletInput.CmdletName -eq 'Set-DistributionGroup' }
                $Set -and
                $Set.CmdletInput.Parameters.ManagedBy -contains 'cccccccc-cccc-cccc-cccc-cccccccccccc' -and
                $Set.CmdletInput.Parameters.ManagedBy -notcontains 'dddddddd-dddd-dddd-dddd-dddddddddddd' -and
                $Set.CmdletInput.Parameters.ManagedBy -notcontains 'drop@contoso.com'
            }
        }
    }

    Context 'Resolving the group type from the group itself' {
        # The posted type comes from an autocomplete option: absent on anything stored before
        # addedFields existed, and stale whenever a group was converted after the option was saved.
        # The endpoint already fetches the group, so that answer wins over what the form claimed.
        BeforeEach {
            # Only the group lookup returns flags; the member lookup keeps its own shape.
            Mock -CommandName New-GraphGetRequest -MockWith {
                [pscustomobject]@{ id = '12345678-1234-1234-1234-123456789012'; displayName = 'All Office'; groupTypes = @(); mailEnabled = $true; securityEnabled = $false }
            } -ParameterFilter { $uri -like '*/groups/*' }
        }

        It 'sends a classic distribution list to Exchange even when the form said Security' {
            $Request = New-GroupRequest -GroupType 'Security' -Body @{
                AddMember = @(New-Member -Upn 'sseck@contoso.com' -Value '87654321-4321-4321-4321-210987654321')
            }

            $null = Invoke-EditGroup -Request $Request

            Should -Invoke New-ExoBulkRequest -Times 1 -Exactly -ParameterFilter {
                $cmdletArray[0].CmdletInput.CmdletName -eq 'Add-DistributionGroupMember'
            }
            Should -Invoke New-GraphBulkRequest -Times 0 -Exactly
        }

        It 'sends a removal from a mislabelled distribution list to Exchange too' {
            $Request = New-GroupRequest -GroupType 'Security' -Body @{
                RemoveMember = @(New-Member -Upn 'sseck@contoso.com' -Value '87654321-4321-4321-4321-210987654321')
            }

            $null = Invoke-EditGroup -Request $Request

            Should -Invoke New-ExoBulkRequest -Times 1 -Exactly -ParameterFilter {
                $cmdletArray[0].CmdletInput.CmdletName -eq 'Remove-DistributionGroupMember'
            }
        }

        It 'routes a mail-enabled security group to Exchange when the form carried no type' {
            Mock -CommandName New-GraphGetRequest -MockWith {
                [pscustomobject]@{ id = '12345678-1234-1234-1234-123456789012'; displayName = 'SG-LIC-M365'; groupTypes = @(); mailEnabled = $true; securityEnabled = $true }
            } -ParameterFilter { $uri -like '*/groups/*' }
            $Request = [pscustomobject]@{
                Body    = [pscustomobject]@{
                    tenantFilter = 'contoso.com'
                    groupName    = 'SG-LIC-M365'
                    groupId      = '12345678-1234-1234-1234-123456789012'
                    AddMember    = @(New-Member -Upn 'sseck@contoso.com' -Value '87654321-4321-4321-4321-210987654321')
                }
                Headers = @{}
                Params  = @{ CIPPEndpoint = 'EditGroup' }
            }

            $null = Invoke-EditGroup -Request $Request

            Should -Invoke New-ExoBulkRequest -Times 1 -Exactly -ParameterFilter {
                $cmdletArray[0].CmdletInput.CmdletName -eq 'Add-DistributionGroupMember'
            }
        }

        It 'keeps a Microsoft 365 group on Graph even though it is mail-enabled' {
            Mock -CommandName New-GraphGetRequest -MockWith {
                [pscustomobject]@{ id = '12345678-1234-1234-1234-123456789012'; displayName = 'IEQ - ALL'; groupTypes = @('Unified'); mailEnabled = $true; securityEnabled = $false }
            } -ParameterFilter { $uri -like '*/groups/*' }
            $Request = New-GroupRequest -GroupType 'Distribution List' -Body @{
                AddMember = @(New-Member -Upn 'sseck@contoso.com' -Value '87654321-4321-4321-4321-210987654321')
            }

            $null = Invoke-EditGroup -Request $Request

            Should -Invoke New-ExoBulkRequest -Times 0 -Exactly
            Should -Invoke New-GraphBulkRequest -Times 1 -Exactly -ParameterFilter { $Requests[0].method -eq 'POST' }
        }

        It 'keeps a plain security group on Graph when the form mislabelled it as a list' {
            Mock -CommandName New-GraphGetRequest -MockWith {
                [pscustomobject]@{ id = '12345678-1234-1234-1234-123456789012'; displayName = 'All-Users'; groupTypes = @(); mailEnabled = $false; securityEnabled = $true }
            } -ParameterFilter { $uri -like '*/groups/*' }
            $Request = New-GroupRequest -GroupType 'Distribution List' -Body @{
                AddMember = @(New-Member -Upn 'sseck@contoso.com' -Value '87654321-4321-4321-4321-210987654321')
            }

            $null = Invoke-EditGroup -Request $Request

            Should -Invoke New-ExoBulkRequest -Times 0 -Exactly
            Should -Invoke New-GraphBulkRequest -Times 1 -Exactly
        }

        It 'lets a device be added to a group the form wrongly called a distribution list' {
            # The refusal is correct for a real Exchange group and wrong for a security group,
            # so it has to follow the resolved type rather than the posted one.
            Mock -CommandName New-GraphGetRequest -MockWith {
                [pscustomobject]@{ id = '12345678-1234-1234-1234-123456789012'; displayName = 'All-Users'; groupTypes = @(); mailEnabled = $false; securityEnabled = $true }
            } -ParameterFilter { $uri -like '*/groups/*' }
            $Request = New-GroupRequest -GroupType 'Distribution List' -Body @{
                AddDevice = @([pscustomobject]@{ label = 'LAPTOP-01'; value = '11111111-2222-3333-4444-555555555555' })
            }

            $Response = Invoke-EditGroup -Request $Request

            $Response.Body.Results | Should -Not -Contain 'Error - Devices cannot be added to a Distribution List group'
            Should -Invoke New-GraphBulkRequest -Times 1 -Exactly -ParameterFilter {
                $Requests[0].body.'@odata.id' -eq 'https://graph.microsoft.com/v1.0/directoryObjects/11111111-2222-3333-4444-555555555555'
            }
        }

        It 'still refuses a device on a group that really is a distribution list' {
            $Request = New-GroupRequest -GroupType 'Security' -Body @{
                AddDevice = @([pscustomobject]@{ label = 'LAPTOP-01'; value = '11111111-2222-3333-4444-555555555555' })
            }

            $Response = Invoke-EditGroup -Request $Request

            Should -Invoke New-GraphBulkRequest -Times 0 -Exactly
            $Response.Body.Results | Should -Contain 'Error - Devices cannot be added to a Distribution List group'
        }
    }

    Context 'Where the group type comes from' {
        It 'falls back to the top-level groupType when the option carries none' {
            # The Add to Group user action posts the type beside the group rather than inside it.
            $Request = [pscustomobject]@{
                Body    = [pscustomobject]@{
                    tenantFilter = 'contoso.com'
                    groupName    = 'All Office'
                    groupId      = '12345678-1234-1234-1234-123456789012'
                    groupType    = 'Distribution List'
                    AddMember    = @(New-Member -Upn 'sseck@contoso.com' -Value '87654321-4321-4321-4321-210987654321')
                }
                Headers = @{}
                Params  = @{ CIPPEndpoint = 'EditGroup' }
            }

            $null = Invoke-EditGroup -Request $Request

            Should -Invoke New-ExoBulkRequest -Times 1 -Exactly -ParameterFilter {
                $cmdletArray[0].CmdletInput.CmdletName -eq 'Add-DistributionGroupMember'
            }
        }

        It 'matches the group type regardless of casing' {
            # /api/ListGroups emits 'Distribution List'; other callers use 'Distribution list'.
            $Request = New-GroupRequest -GroupType 'Distribution list' -Body @{
                AddMember = @(New-Member -Upn 'sseck@contoso.com' -Value '87654321-4321-4321-4321-210987654321')
            }

            $null = Invoke-EditGroup -Request $Request

            Should -Invoke New-ExoBulkRequest -Times 1 -Exactly
        }
    }
}
