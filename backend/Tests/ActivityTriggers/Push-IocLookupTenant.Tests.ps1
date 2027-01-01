BeforeAll {
    $BackendRoot = Split-Path -Parent (Split-Path -Parent (Split-Path -Parent $PSCommandPath))
    . (Join-Path $BackendRoot 'Modules/CIPPActivityTriggers/Public/Entrypoints/Activity Triggers/IOC Lookup/Push-IocLookupTenant.ps1')
    . (Join-Path $BackendRoot 'Modules/CIPPCore/Public/BEC/ConvertTo-CIPPBecHostAddress.ps1')
    . (Join-Path $BackendRoot 'Modules/CIPPCore/Public/ConvertTo-CIPPODataFilterValue.ps1')

    function Get-CIPPTable { param($TableName) @{ Name = $TableName } }
    function Get-CIPPAzDataTableEntity { param($Name, $Filter) }
    function Add-CIPPAzDataTableEntity { param($Name, $Entity, [switch]$Force) }
    function New-GraphBulkRequest { param($Requests, $tenantid, $asapp, $Version) }
    function Search-CIPPBecAuditLog { param($TenantFilter, $StartDate, $EndDate, $IPAddresses) }
    function Write-LogMessage { param($API, $tenant, $message, $LogData, $sev) }
    function Get-CippException { param($Exception) }

    $script:Item = @{ LookupId = 'aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa'; customerId = 'g1'; TenantFilter = 'contoso.com' }
    $script:SignIn = {
        param($Id, $Address, $Agent = 'Mozilla/5.0', $AppId = 'app-0', $Error = 0, $Upn = 'adele@contoso.com')
        [pscustomobject]@{ id = $Id; createdDateTime = '2026-12-25T03:46:00Z'; userPrincipalName = $Upn; servicePrincipalName = 'MSPbots'; appDisplayName = 'Azure CLI'; appId = $AppId; ipAddress = $Address; userAgent = $Agent; status = [pscustomobject]@{ errorCode = $Error }; location = [pscustomobject]@{ countryOrRegion = 'US' } }
    }
}

Describe 'Push-IocLookupTenant' {
    BeforeEach {
        $script:Indicators = @(@{ Type = 'IP'; Value = '192.34.22.4' })
        $script:Saved = [System.Collections.Generic.List[object]]::new()
        $script:Sent = @()
        $script:AppSent = [System.Collections.Generic.List[object]]::new()
        $script:Answers = { param($Request) @() }
        $script:Audit = [pscustomobject]@{ Records = @(); Complete = $true }
        Mock Get-CIPPAzDataTableEntity {
            [pscustomobject]@{ RowKey = $script:Item.LookupId; Indicators = (ConvertTo-Json -InputObject @($script:Indicators) -Compress); StartDate = '2026-12-21T00:00:00.0000000Z'; EndDate = '2026-12-28T00:00:00.0000000Z' }
        }
        Mock Add-CIPPAzDataTableEntity { foreach ($Row in @($Entity)) { $script:Saved.Add($Row) } }
        Mock New-GraphBulkRequest {
            if ($Requests[0].url -like 'auditLogs/signIns*') { $script:Sent = @($Requests) } else { $script:AppSent.AddRange(@($Requests)) }
            foreach ($Request in $Requests) { [pscustomobject]@{ id = $Request.id; status = 200; body = [pscustomobject]@{ value = @(& $script:Answers $Request) } } }
        }
        Mock Search-CIPPBecAuditLog { $script:Audit }
        Mock Write-LogMessage { }
        $script:Matches = { @($script:Saved.Where({ $_.RowKey -like 'M|*' })) }
        $script:State = { @($script:Saved.Where({ $_.RowKey -eq 'T|g1' }))[-1] }
    }

    It 'asks the sign-in log for user, background and app sign-ins, one property per request, inside the period' {
        $script:Indicators = @(@{ Type = 'IP'; Value = '192.34.22.4' }, @{ Type = 'IP'; Value = '47.74.8.171' }, @{ Type = 'UserAgent'; Value = 'Python-urllib/3.6' }, @{ Type = 'AppId'; Value = '04b07795-8ddb-461a-bbee-02f9e1bf7b46' })
        Push-IocLookupTenant -Item $script:Item

        $script:Sent.Count | Should -Be 9
        @($script:Sent.url -like "*(ipAddress eq '192.34.22.4' or ipAddress eq '192.34.22.X' or ipAddress eq '47.74.8.171' or ipAddress eq '47.74.8.XXX') and createdDateTime ge 2026-12-21T00:00:00Z and createdDateTime le 2026-12-28T00:00:00Z*").Count | Should -Be 3
        @($script:Sent.url -like "*(contains(userAgent,'Python-urllib/3.6'))*").Count | Should -Be 3
        @($script:Sent.url -like "*(appId eq '04b07795-8ddb-461a-bbee-02f9e1bf7b46')*").Count | Should -Be 3
        foreach ($Kind in 'interactiveUser', 'nonInteractiveUser', 'servicePrincipal') { @($script:Sent.url -like "*t eq '$Kind'*").Count | Should -Be 3 }
        Should -Invoke New-GraphBulkRequest -Times 2 -Exactly -ParameterFilter { $tenantid -eq 'contoso.com' -and $asapp -eq $true -and $Version -eq 'beta' }
    }

    It 'sends at most ten addresses in one request' {
        $script:Indicators = @(1..23 | ForEach-Object { @{ Type = 'IP'; Value = "198.51.100.$_" } })
        Push-IocLookupTenant -Item $script:Item

        $script:Sent.Count | Should -Be 9
    }

    It 'asks for a range by its /24 prefixes and keeps only addresses inside it' {
        $script:Indicators = @(@{ Type = 'Range'; Value = '150.40.118.0/23' }, @{ Type = 'Range'; Value = '31.58.214.128/25' }, @{ Type = 'Range'; Value = '102.206.0.0/16' })
        $script:Answers = {
            param($Request)
            if ($Request.url -like "*t eq 'interactiveUser'*") {
                & $script:SignIn 's1' '150.40.119.200'
                & $script:SignIn 's2' '31.58.214.5'
                & $script:SignIn 's3' '31.58.214.130'
            }
        }
        Push-IocLookupTenant -Item $script:Item

        $Filter = [string]$script:Sent[0].url
        $Filter | Should -BeLike "*startswith(ipAddress,'150.40.118.') or startswith(ipAddress,'150.40.119.') or startswith(ipAddress,'31.58.214.') or startswith(ipAddress,'102.206.')*"
        $Found = & $script:Matches
        @($Found.ForEach({ $_['Address'] }) | Sort-Object) | Should -Be @('150.40.119.200', '31.58.214.130')
        @($Found.ForEach({ $_['Indicator'] }) | Sort-Object) | Should -Be @('150.40.118.0/23', '31.58.214.128/25')
    }

    It 'records who, when, from where and how it ended for each sign-in, once, named by the indicator it matched' {
        $script:Indicators = @(@{ Type = 'IP'; Value = '192.34.22.4' }, @{ Type = 'UserAgent'; Value = 'python-urllib' })
        $script:Answers = {
            param($Request)
            if ($Request.url -like "*t eq 'servicePrincipal'*") { & $script:SignIn 'a1' '192.34.22.4' 'Apache-HttpClient' 'app-1' 0 $null }
            if ($Request.url -like "*t eq 'interactiveUser'*") { & $script:SignIn 'u1' '203.0.113.9' 'Python-urllib/3.6' 'app-2' 50126 }
        }
        Push-IocLookupTenant -Item $script:Item

        $Found = & $script:Matches
        $Found.Count | Should -Be 2
        $App = $Found.Where({ $_.Source -eq 'App sign-in' })[0]
        $App.Account | Should -Be 'MSPbots'
        $App.Indicator | Should -Be '192.34.22.4'
        $App.Result | Should -Be 'Succeeded'
        $App.Tenant | Should -Be 'g1'
        $App.PartitionKey | Should -Be $script:Item.LookupId
        $User = $Found.Where({ $_.Source -eq 'Interactive sign-in' })[0]
        $User.Account | Should -Be 'adele@contoso.com'
        $User.Indicator | Should -Be 'python-urllib'
        $User.Result | Should -Be 'Failed (50126)'
        $User.Country | Should -Be 'US'
        (& $script:State).Status | Should -Be 'Done'
        (& $script:State).Matches | Should -Be 2
    }

    It 'searches the audit log for the single addresses only, and keeps the operation but nothing about its subject' {
        $script:Indicators = @(@{ Type = 'IP'; Value = '192.34.22.4' }, @{ Type = 'Range'; Value = '31.58.214.0/24' }, @{ Type = 'UserAgent'; Value = 'Python-urllib/3.6' })
        $script:Audit = [pscustomobject]@{ Complete = $true; Records = @([pscustomobject]@{ CreationDate = '2026-12-25T03:53:00'; Operation = 'FileDownloaded'; UserId = 'megan@contoso.com'; AuditData = [pscustomobject]@{ ClientIP = '192.34.22.4:51234'; ResultStatus = 'Succeeded'; ObjectId = 'https://contoso.sharepoint.com/Payroll.xlsx'; SourceFileName = 'Payroll.xlsx' } }) }
        Push-IocLookupTenant -Item $script:Item

        Should -Invoke Search-CIPPBecAuditLog -Times 1 -Exactly -ParameterFilter { @($IPAddresses) -join ',' -eq '192.34.22.4' -and $TenantFilter -eq 'contoso.com' }
        $Row = @(& $script:Matches)[0]
        $Row.Source | Should -Be 'Audit log'
        $Row.Operation | Should -Be 'FileDownloaded'
        $Row.Account | Should -Be 'megan@contoso.com'
        $Row.Indicator | Should -Be '192.34.22.4'
        ($Row.Values -join ' ') | Should -Not -Match 'Payroll'
    }

    It 'finds a user agent that contains the text as entered, so a version finds only that version' {
        $script:Indicators = @(@{ Type = 'UserAgent'; Value = 'Python-urllib/3.6' }, @{ Type = 'UserAgent'; Value = 'Mozilla/5.0 (X11) EvilTool' })
        $script:Answers = {
            param($Request)
            if ($Request.url -like "*t eq 'interactiveUser'*") {
                & $script:SignIn 's1' '203.0.113.9' 'Mozilla/5.0 python-urllib/3.11'
                & $script:SignIn 's2' '203.0.113.9' 'Mozilla/5.0 python-urllib/3.6 extra'
            }
        }
        Push-IocLookupTenant -Item $script:Item

        [string]$script:Sent[0].url | Should -BeLike "*(contains(userAgent,'Python-urllib/3.6') or contains(userAgent,'Mozilla/5.0 (X11) EvilTool'))*"
        @($script:Sent.url -like '*$select*').Count | Should -Be 0
        $Found = @(& $script:Matches)
        $Found.Count | Should -Be 1
        $Found[0].UserAgent | Should -Be 'Mozilla/5.0 python-urllib/3.6 extra'
        $Found[0].Indicator | Should -Be 'Python-urllib/3.6'
    }

    It 'finds a partner sign-in whose address the log hides, by the digits still shown, and says so' {
        $script:Indicators = @(@{ Type = 'IP'; Value = '192.34.22.4' }, @{ Type = 'IP'; Value = '52.147.33.140' }, @{ Type = 'Range'; Value = '38.179.74.0/24' }, @{ Type = 'Range'; Value = '31.58.214.16/28' })
        $script:Answers = {
            param($Request)
            if ($Request.url -like "*t eq 'nonInteractiveUser'*") {
                & $script:SignIn 'p1' '192.34.22.X'
                & $script:SignIn 'p2' '38.179.74.XXX'
                & $script:SignIn 'p3' '31.58.214.XX'
                & $script:SignIn 'p4' '31.58.214.XXX'
                & $script:SignIn 'p5' '52.147.33.XX'
            }
        }
        Push-IocLookupTenant -Item $script:Item

        @($script:Sent.url -like "*(ipAddress eq '192.34.22.4' or ipAddress eq '192.34.22.X' or ipAddress eq '52.147.33.140' or ipAddress eq '52.147.33.XXX')*").Count | Should -Be 3
        $Found = & $script:Matches
        @($Found.ForEach({ "$($_['Address'])=$($_['Indicator'])" }) | Sort-Object) | Should -Be @('192.34.22.X=192.34.22.4', '31.58.214.XX=31.58.214.16/28', '38.179.74.XXX=38.179.74.0/24')
        foreach ($Row in $Found) { $Row.Detail | Should -BeLike "*hides the end of a partner's address*" }
        Should -Invoke Search-CIPPBecAuditLog -Times 1 -Exactly -ParameterFilter { (@($IPAddresses) | Sort-Object) -join ',' -eq '192.34.22.4,52.147.33.140' }
    }

    It 'finds accounts by the start of their name: sign-ins, accounts also deleted ones, and changes to and by them' {
        $script:Indicators = @(@{ Type = 'UserName'; Value = 'zz' })
        $script:Answers = {
            param($Request)
            switch -Wildcard ($Request.url) {
                "auditLogs/signIns*t eq 'interactiveUser'*" { & $script:SignIn 's1' '203.0.113.9' 'Mozilla/5.0' 'app-0' 0 'zzpt7046@contoso.com' }
                'users?*' { [pscustomobject]@{ id = 'u1'; userPrincipalName = 'zzpt7046@contoso.com'; displayName = 'ZZ PT 7046'; createdDateTime = '2026-12-20T01:00:00Z'; accountEnabled = $true } }
                'directory/deletedItems*' { [pscustomobject]@{ id = 'u2'; userPrincipalName = 'zz7906probe@contoso.com'; displayName = 'zz7906probe'; createdDateTime = '2026-12-19T01:00:00Z'; deletedDateTime = '2026-12-20T02:00:00Z' } }
                'auditLogs/directoryAudits?*targetResources*' { [pscustomobject]@{ id = 'a1'; activityDateTime = '2026-12-20T01:00:00Z'; activityDisplayName = 'Add user'; result = 'success'; initiatedBy = [pscustomobject]@{ user = [pscustomobject]@{ userPrincipalName = 'user_1@partner.example'; ipAddress = '' } }; targetResources = @([pscustomobject]@{ type = 'User'; userPrincipalName = 'zzpt7046@contoso.com' }) } }
                'auditLogs/directoryAudits?*initiatedBy*' { [pscustomobject]@{ id = 'a2'; activityDateTime = '2026-12-20T01:10:00Z'; activityDisplayName = 'Add member to role'; result = 'success'; initiatedBy = [pscustomobject]@{ user = [pscustomobject]@{ userPrincipalName = 'zzpt7046@contoso.com'; ipAddress = '38.179.74.9' } }; targetResources = @([pscustomobject]@{ type = 'Role'; displayName = 'Global Administrator' }) } }
            }
        }
        Push-IocLookupTenant -Item $script:Item

        $script:Sent.Count | Should -Be 2
        @($script:Sent.url -like "*(startswith(userPrincipalName,'zz'))*").Count | Should -Be 2
        @($script:Sent.url -like "*t eq 'servicePrincipal'*").Count | Should -Be 0
        @($script:AppSent.url -like "users?*startswith(displayName,'zz')*").Count | Should -Be 1
        $Found = & $script:Matches
        @($Found.ForEach({ "$($_['Source'])|$($_['Account'])|$($_['Indicator'])" }) | Sort-Object) | Should -Be @(
            'Account in the tenant|zz7906probe@contoso.com|UserName: zz'
            'Account in the tenant|zzpt7046@contoso.com|UserName: zz'
            'Change to the account|user_1@partner.example|UserName: zz'
            'Done by the account|zzpt7046@contoso.com|UserName: zz'
            'Interactive sign-in|zzpt7046@contoso.com|UserName: zz'
        )
        $Found.Where({ $_.Result -eq 'Deleted' })[0].Detail | Should -Be 'Display name zz7906probe. Deleted on 2026-12-20.'
        $State = & $script:State
        $State.Level | Should -Be 'Activity found'
        $State.Finding | Should -BeLike '*2 accounts have a reported name. 2 changes were made by or to accounts with a reported name.'
        @(($State.Checks | ConvertFrom-Json).Check) | Should -Be @('SignIns', 'Accounts', 'AccountActivity')
    }

    It 'also searches the audit log for an address inside a range that signed in, and names the range' {
        $script:Indicators = @(@{ Type = 'Range'; Value = '31.58.214.0/24' })
        $script:Answers = { param($Request) if ($Request.url -like "*t eq 'interactiveUser'*") { & $script:SignIn 's1' '31.58.214.9' } }
        $script:Audit = [pscustomobject]@{ Complete = $true; Records = @([pscustomobject]@{ CreationDate = '2026-12-25T03:53:00'; Operation = 'New-InboxRule'; UserId = 'megan@contoso.com'; AuditData = [pscustomobject]@{ ClientIP = '31.58.214.9' } }) }
        Push-IocLookupTenant -Item $script:Item

        Should -Invoke Search-CIPPBecAuditLog -Times 1 -Exactly -ParameterFilter { @($IPAddresses) -join ',' -eq '31.58.214.9' }
        @(& $script:Matches).Where({ $_.Source -eq 'Audit log' })[0].Indicator | Should -Be '31.58.214.0/24'
    }

    It 'checks an app for being installed, its permissions, changes made to it and what it did' {
        $AppId = '04b07795-8ddb-461a-bbee-02f9e1bf7b46'
        $script:Indicators = @(@{ Type = 'AppId'; Value = $AppId })
        $script:Answers = {
            param($Request)
            switch -Wildcard ($Request.url) {
                'servicePrincipals?*' { [pscustomobject]@{ id = 'sp-1'; appId = '04b07795-8ddb-461a-bbee-02f9e1bf7b46'; displayName = 'Vendor App'; accountEnabled = $true; createdDateTime = '2026-01-05T10:00:00Z'; passwordCredentials = @([pscustomobject]@{ keyId = 'k1' }); keyCredentials = @() } }
                '*initiatedBy/app/appId eq*' { [pscustomobject]@{ id = 'a1'; activityDateTime = '2026-12-24T01:00:00Z'; activityDisplayName = 'Add member to role'; result = 'success'; initiatedBy = [pscustomobject]@{ app = [pscustomobject]@{ displayName = 'Vendor App' } }; targetResources = @([pscustomobject]@{ type = 'User'; userPrincipalName = 'new.admin@contoso.com' }) } }
                "*t/id eq 'sp-1'*" {
                    [pscustomobject]@{ id = 'a2'; activityDateTime = '2026-12-23T01:00:00Z'; activityDisplayName = 'Add service principal credentials'; result = 'success'; initiatedBy = [pscustomobject]@{ user = [pscustomobject]@{ userPrincipalName = 'megan@contoso.com'; ipAddress = '203.0.113.9' } }; targetResources = @([pscustomobject]@{ type = 'ServicePrincipal'; displayName = 'Vendor App' }) }
                    [pscustomobject]@{ id = 'a1'; activityDateTime = '2026-12-24T01:00:00Z'; activityDisplayName = 'Add member to role' }
                }
                '*oauth2PermissionGrants' { [pscustomobject]@{ scope = 'Mail.Read User.Read' } }
                '*appRoleAssignments' { [pscustomobject]@{ resourceDisplayName = 'Microsoft Graph' } }
            }
        }
        Push-IocLookupTenant -Item $script:Item

        @($script:AppSent.url -like "servicePrincipals?`$filter=appId in ('$AppId')*").Count | Should -Be 1
        @($script:AppSent.url -like "auditLogs/directoryAudits?`$filter=initiatedBy/app/appId eq '$AppId' and activityDateTime ge 2026-12-21T00:00:00Z*").Count | Should -Be 1
        @($script:AppSent.url -like "*targetResources/any(t: t/id eq 'sp-1')*").Count | Should -Be 1
        $Found = @(& $script:Matches)
        $Found.Count | Should -Be 3
        $App = $Found.Where({ $_.Source -eq 'App in the tenant' })[0]
        $App.Account | Should -Be 'Vendor App'
        $App.Time | Should -Be '2026-01-05T10:00:00Z'
        $App.Detail | Should -Be '1 secrets or certificates are set on it in this tenant. It can act for users with: Mail.Read, User.Read. It has its own permissions on: Microsoft Graph.'
        $Change = $Found.Where({ $_.Source -eq 'Change to the app' })[0]
        $Change.Operation | Should -Be 'Add service principal credentials'
        $Change.Account | Should -Be 'megan@contoso.com'
        $Change.Address | Should -Be '203.0.113.9'
        $Did = $Found.Where({ $_.Source -eq 'Done by the app' })[0]
        $Did.Operation | Should -Be 'Add member to role'
        $Did.Detail | Should -Be 'User: new.admin@contoso.com'
        $Did.Indicator | Should -Be $AppId
        $State = & $script:State
        $State.Level | Should -Be 'Activity found'
        $State.Finding | Should -Be '1 app from the list is installed. 2 changes were made by or to those apps.'
        $State.AppsInstalled | Should -Be 1
        @(($State.Checks | ConvertFrom-Json).Check) | Should -Be @('SignIns', 'AppInstalled', 'AppCredentials', 'AppChanges', 'AppActivity')
        $App.ServicePrincipalId | Should -Be 'sp-1'
        $Did.ServicePrincipalId | Should -Be 'sp-1'
        Should -Invoke Search-CIPPBecAuditLog -Times 0 -Exactly
    }

    It 'finds an app by the start of its name and checks it like an app id, named as it was entered' {
        $script:Indicators = @(@{ Type = 'AppName'; Value = 'Foxit' })
        $script:Answers = {
            param($Request)
            switch -Wildcard ($Request.url) {
                "servicePrincipals?`$filter=startswith(displayName,'Foxit')*" { [pscustomobject]@{ appId = '11111111-1111-1111-1111-111111111111'; displayName = 'Foxit PDF Editor' } }
                'servicePrincipals?$filter=appId in*' { [pscustomobject]@{ id = 'sp-9'; appId = '11111111-1111-1111-1111-111111111111'; displayName = 'Foxit PDF Editor'; accountEnabled = $true; passwordCredentials = @(); keyCredentials = @() } }
                "*t eq 'servicePrincipal'*" { & $script:SignIn 's1' '203.0.113.9' 'x' '11111111-1111-1111-1111-111111111111' }
            }
        }
        Push-IocLookupTenant -Item $script:Item

        [string]$script:Sent[0].url | Should -BeLike "*(appId eq '11111111-1111-1111-1111-111111111111')*"
        $Found = @(& $script:Matches)
        @($Found.ForEach({ $_['Source'] }) | Sort-Object) | Should -Be @('App in the tenant', 'App sign-in')
        @($Found.ForEach({ $_['Indicator'] }) | Sort-Object -Unique) | Should -Be @('AppName: Foxit')
        (& $script:State).AppsInstalled | Should -Be 1
    }

    It 'records the app checks as done when no app has the name' {
        $script:Indicators = @(@{ Type = 'AppName'; Value = 'Foxit' })
        Push-IocLookupTenant -Item $script:Item

        $State = & $script:State
        $State.Status | Should -Be 'Done'
        @(($State.Checks | ConvertFrom-Json).Check) | Should -Be @('SignIns', 'AppInstalled', 'AppCredentials', 'AppChanges', 'AppActivity')
    }

    It 'reports a secret added in the period to an app registration, and leaves out older ones' {
        $AppId = '04b07795-8ddb-461a-bbee-02f9e1bf7b46'
        $script:Indicators = @(@{ Type = 'AppId'; Value = $AppId })
        $script:Answers = {
            param($Request)
            switch -Wildcard ($Request.url) {
                'servicePrincipals?*' { [pscustomobject]@{ id = 'sp-1'; appId = '04b07795-8ddb-461a-bbee-02f9e1bf7b46'; displayName = 'Foxit SSO'; passwordCredentials = @(); keyCredentials = @() } }
                'applications?*' {
                    [pscustomobject]@{ id = 'app-1'; appId = '04b07795-8ddb-461a-bbee-02f9e1bf7b46'; displayName = 'Foxit SSO'; keyCredentials = @(); passwordCredentials = @(
                            [pscustomobject]@{ keyId = 'k-new'; displayName = 'sync'; startDateTime = '2026-12-26T10:00:00Z'; endDateTime = '2027-12-26T10:00:00Z' }
                            [pscustomobject]@{ keyId = 'k-old'; displayName = 'original'; startDateTime = '2026-01-05T10:00:00Z' }
                        )
                    }
                }
            }
        }
        Push-IocLookupTenant -Item $script:Item

        @($script:AppSent.url -like "*targetResources/any(t: t/id eq 'app-1')*").Count | Should -Be 1
        $Added = @(& $script:Matches).Where({ $_.Source -eq 'Credential added to the app' })
        $Added.Count | Should -Be 1
        $Added[0].Operation | Should -Be 'Secret added'
        $Added[0].Detail | Should -Be 'Named sync. Valid until 2027-12-26.'
        $Added[0].ServicePrincipalId | Should -Be 'sp-1'
        $State = & $script:State
        $State.Level | Should -Be 'Activity found'
        $State.Finding | Should -Be '1 app from the list is installed. 1 secret or certificate was added to those apps.'
    }

    It 'says the app is not there when the tenant does not have it, and asks nothing more about it' {
        $script:Indicators = @(@{ Type = 'AppId'; Value = '04b07795-8ddb-461a-bbee-02f9e1bf7b46' })
        Push-IocLookupTenant -Item $script:Item

        $script:AppSent.Count | Should -Be 3
        $State = & $script:State
        $State.Level | Should -Be ''
        $State.Matches | Should -Be 0
        @(($State.Checks | ConvertFrom-Json).Status) | Should -Be @('Done', 'Done', 'Done', 'Done', 'Done')
    }

    It 'sums a tenant up: who had activity, who was only tried, and which checks could not be done' {
        $script:Answers = {
            param($Request)
            if ($Request.url -like "*t eq 'interactiveUser'*") {
                & $script:SignIn 's1' '192.34.22.4' 'Edge' 'app' 0
                & $script:SignIn 's2' '192.34.22.4' 'Edge' 'app' 50126
            }
        }
        $script:Audit = [pscustomobject]@{ Records = @(); Complete = $false; Cap = 'page cap reached' }
        Push-IocLookupTenant -Item $script:Item

        $State = & $script:State
        $State.Level | Should -Be 'Activity found'
        $State.AccountsReached | Should -Be 1
        $State.AccountsTried | Should -Be 0
        $State.Finding | Should -Be '1 account had activity.'
        $Checks = $State.Checks | ConvertFrom-Json
        @($Checks.Check) | Should -Be @('SignIns', 'AuditLog')
        @($Checks.Status) | Should -Be @('Done', 'Partial')
    }

    It 'keeps the newest of each indicator in turn when a tenant has too many matches' {
        $script:Indicators = @(@{ Type = 'IP'; Value = '192.34.22.4' }, @{ Type = 'UserName'; Value = 'zz' })
        $script:Audit = [pscustomobject]@{ Complete = $true; Records = @(foreach ($i in 1..2100) { [pscustomobject]@{ CreationDate = '2026-12-27T00:00:00'; Operation = 'UserLoggedIn'; UserId = "u$i@contoso.com"; AuditData = [pscustomobject]@{ ClientIP = '192.34.22.4'; ResultStatus = 'Succeeded' } } }) }
        $script:Answers = { param($Request) if ($Request.url -like 'users?*') { [pscustomobject]@{ id = 'u1'; userPrincipalName = 'zzpt7046@contoso.com'; displayName = 'ZZ PT 7046'; createdDateTime = '2026-12-19T01:00:00Z'; accountEnabled = $true } } }
        Push-IocLookupTenant -Item $script:Item

        $Found = @(& $script:Matches)
        $Found.Count | Should -Be 2000
        @($Found.Where({ $_.Source -eq 'Account in the tenant' })).Count | Should -Be 1
        (& $script:State).Notes | Should -BeLike '*2101 matches; the newest of each indicator are kept, 2000 in all.*'
    }

    It 'does not search the audit log when there is no single address' {
        $script:Indicators = @(@{ Type = 'UserAgent'; Value = 'Python-urllib/3.6' })
        Push-IocLookupTenant -Item $script:Item

        Should -Invoke Search-CIPPBecAuditLog -Times 0 -Exactly
    }

    It 'says so when the tenant has no sign-in log, and still searches the audit log' {
        Mock New-GraphBulkRequest { foreach ($Request in $Requests) { [pscustomobject]@{ id = $Request.id; status = 403; body = [pscustomobject]@{ error = [pscustomobject]@{ message = 'Neither tenant is B2C or tenant doesn''t have premium license' } } } } }
        Push-IocLookupTenant -Item $script:Item

        $State = & $script:State
        $State.Status | Should -Be 'Done'
        $State.Notes | Should -BeLike '*no Microsoft Entra ID P1 or P2 licence*'
        Should -Invoke Search-CIPPBecAuditLog -Times 1 -Exactly
    }

    It 'marks the tenant failed with the reason when the search throws, and logs it' {
        Mock New-GraphBulkRequest { throw 'Could not get token' }
        Push-IocLookupTenant -Item $script:Item

        $State = & $script:State
        $State.Status | Should -Be 'Failed'
        $State.Notes | Should -BeLike '*Could not get token*'
        Should -Invoke Write-LogMessage -Times 1 -Exactly -ParameterFilter { $sev -eq 'Error' }
    }

    It 'notes an audit log search that stopped early' {
        $script:Audit = [pscustomobject]@{ Records = @(); Complete = $false; Cap = 'page cap reached' }
        Push-IocLookupTenant -Item $script:Item

        (& $script:State).Notes | Should -BeLike '*stopped early (page cap reached)*'
    }

    It 'does nothing for a lookup that was deleted while it waited' {
        Mock Get-CIPPAzDataTableEntity { }
        Push-IocLookupTenant -Item $script:Item

        $script:Saved.Count | Should -Be 0
        Should -Invoke New-GraphBulkRequest -Times 0 -Exactly
    }
}
