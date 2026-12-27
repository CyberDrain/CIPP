BeforeAll {
    $RepoRoot = Split-Path -Parent (Split-Path -Parent (Split-Path -Parent $PSCommandPath))
    Add-Type -Path (Join-Path $RepoRoot 'Shared/CIPPSharp/bin/CIPPSharp.dll')
    class HttpResponseContext { [int]$StatusCode; [object]$Body }
    $TypeAccelerators = [PowerShell].Assembly.GetType('System.Management.Automation.TypeAccelerators')
    if (-not ([System.Management.Automation.PSTypeName]'HttpStatusCode').Type) {
        $TypeAccelerators::Add('HttpStatusCode', [System.Net.HttpStatusCode])
    }
    function Test-CippTemplateWriteAccess { param($PartitionKey, $RowKey) $true }
    function Get-CippTable { param($tablename) @{ TableName = $tablename } }
    function Get-CIPPAzDataTableEntity { param($TableName, $Filter, $Property) }
    function Add-CIPPAzDataTableEntity { param($TableName, $Entity, [switch]$Force) }
    function Remove-CIPPAzDataTableEntity { param($TableName, $Entity, [switch]$Force) }
    function Write-LogMessage { param($headers, $API, $tenant, $message, $sev, $LogData) }
    function Get-CippException { param($Exception) [pscustomobject]@{ NormalizedError = $Exception.Exception.Message } }
    function Get-CIPPTextReplacement { param($TenantFilter, $Text, [switch]$EscapeForJson) $Text.Replace('%dept%', 'Sales') }
    function New-CIPPDbRequest { param($TenantFilter, $Type, $Fields, [switch]$AsDictionary) }
    function Get-CIPPDbItem { param($TenantFilter, $Partition, $Type, [switch]$CountsOnly) [PSCustomObject]@{ DataCount = 1 } }
    function Get-Tenants { param($TenantFilter) [PSCustomObject]@{ defaultDomainName = 'contoso.com' } }
    function ConvertTo-CIPPODataFilterValue { param($Value, $Type) "$Value" }
    function Get-CIPPTenantLookup { param($Tenants) @{ 'customer-1' = [PSCustomObject]@{ defaultDomainName = 'contoso.com' } } }
    function Get-CIPPAudienceTarget { param($TenantFilter, $AudienceId) }
    foreach ($Name in 'Get-CippErrorStatusCode', 'Get-CIPPAudienceTemplate', 'Get-CIPPAudiencePropertyCatalog', 'Invoke-CIPPAudienceEvaluation', 'Resolve-CIPPAudienceNode', 'Get-CIPPAudienceGroupMember',
        'Invoke-AddAudienceTemplate', 'Invoke-ListAudienceTemplates', 'Invoke-RemoveAudienceTemplate', 'Invoke-ExecAudiencePreview', 'Invoke-ListAudienceProperties', 'Invoke-ListAudiencePropertyValues', 'Invoke-ListAudienceTargets') {
        . (Get-ChildItem -Path (Join-Path $RepoRoot 'Modules') -Recurse -Filter "$Name.ps1" -File | Select-Object -First 1 -ExpandProperty FullName)
    }

    $script:SalesId = '11111111-1111-1111-1111-111111111111'
    $script:Rows = @{}
    function Save-Template($Id, $Name, $Rule) {
        $script:Rows[$Id] = [PSCustomObject]@{ PartitionKey = 'AudienceTemplate'; RowKey = $Id; JSON = ([PSCustomObject]@{ GUID = $Id; name = $Name; rules = @{ users = $Rule } } | ConvertTo-Json -Depth 20 -Compress) }
    }
    function Invoke-Endpoint($Name, $Body, $Query = @{}) {
        & "Invoke-$Name" -Request ([pscustomobject]@{ Params = @{ CIPPEndpoint = $Name }; Headers = @{}; Body = $Body; Query = [pscustomobject]$Query }) -TriggerMetadata $null
    }
    $script:SalesRule = [PSCustomObject]@{ match = 'all'; conditions = @([PSCustomObject]@{ property = 'department'; operator = 'eq'; value = '%dept%' }) }
}

Describe 'Audience template endpoints' {
    BeforeEach {
        $script:Rows = @{}
        Save-Template $script:SalesId 'Sales' $script:SalesRule
        $script:Saved = $null
        Mock Get-CIPPAzDataTableEntity { @($script:Rows.Values) }
        Mock Add-CIPPAzDataTableEntity { $script:Saved = $Entity }
        Mock Remove-CIPPAzDataTableEntity { }
        Mock Write-LogMessage { }
        Mock New-CIPPDbRequest {
            if ($Type -eq 'Users') {
                [CIPP.CippJson]::ConvertFromJsonToDictionary('[{"id":"u1","userPrincipalName":"jane@contoso.com","displayName":"Jane","department":"Sales"},{"id":"u2","userPrincipalName":"amy@contoso.com","displayName":"Amy","department":"IT"}]', [string[]]$Fields)
            }
        }
    }

    It 'saves a valid audience and logs it' {
        $Response = Invoke-Endpoint 'AddAudienceTemplate' ([pscustomobject]@{ name = 'Enabled sales'; description = 'x'; rules = @{ users = [PSCustomObject]@{ match = 'all'; conditions = @([PSCustomObject]@{ property = 'groupMember'; operator = 'in'; value = @("audience:$script:SalesId") }) } } })
        $Response.StatusCode | Should -Be 200
        $script:Saved.PartitionKey | Should -Be 'AudienceTemplate'
        ($script:Saved.JSON | ConvertFrom-Json).rules.users.conditions[0].value | Should -Be "audience:$script:SalesId"
        $Saved = $script:Saved.JSON | ConvertFrom-Json
        $Saved.groupType | Should -Be 'security'
        $Saved.adoptExisting | Should -BeFalse
        $Saved.recreateIfMissing | Should -BeTrue
        $Saved.maxRemovalPercent | Should -BeNullOrEmpty
        $Saved.removeMembers | Should -BeTrue
        $Saved.allowEmptyGroup | Should -BeTrue
        $Saved.roleAssignable | Should -BeFalse
        $Saved.rules.devices | Should -BeNullOrEmpty
        $Saved.PSObject.Properties.Name | Should -Not -Contain 'limitRemovals'
        Should -Invoke Write-LogMessage -Times 1 -Exactly -ParameterFilter { $sev -eq 'Info' }
    }

    It 'refuses <Case> with 400 and saves nothing' -ForEach @(
        @{ Case = 'a missing name'; Body = @{ rules = @{ users = @{ match = 'all'; conditions = @(@{ property = 'department'; operator = 'eq'; value = 'x' }) } } } }
        @{ Case = 'no rules'; Body = @{ name = 'x' } }
        @{ Case = 'empty rules'; Body = @{ name = 'x'; rules = @{} } }
        @{ Case = 'rules only for an unknown member type'; Body = @{ name = 'x'; rules = @{ printers = @{ match = 'all'; conditions = @(@{ property = 'department'; operator = 'eq'; value = 'x' }) } } } }
        @{ Case = 'devices in a mail-enabled group'; Body = @{ name = 'x'; groupType = 'mailEnabledSecurity'; rules = @{ devices = @{ match = 'all'; conditions = @(@{ property = 'devices.isCompliant'; operator = 'eq'; value = $true }) } } } }
        @{ Case = 'groups in a role-assignable group'; Body = @{ name = 'x'; roleAssignable = $true; rules = @{ groups = @{ match = 'all'; conditions = @(@{ property = 'groups.isAssignableToRole'; operator = 'eq'; value = $true }) } } } }
        @{ Case = 'a user property in a device audience'; Body = @{ name = 'x'; rules = @{ devices = @{ match = 'all'; conditions = @(@{ property = 'department'; operator = 'eq'; value = 'x' }) } } } }
        @{ Case = 'a role-assignable mail-enabled group'; Body = @{ name = 'x'; groupType = 'mailEnabledSecurity'; roleAssignable = $true; rules = @{ users = @{ match = 'all'; conditions = @(@{ property = 'department'; operator = 'eq'; value = 'x' }) } } } }
        @{ Case = 'a removal limit over 100%'; Body = @{ name = 'x'; maxRemovalPercent = 150; rules = @{ users = @{ match = 'all'; conditions = @(@{ property = 'department'; operator = 'eq'; value = 'x' }) } } } }
        @{ Case = 'a description longer than Entra allows'; Body = @{ name = 'x'; description = ('d' * 1025); rules = @{ users = @{ match = 'all'; conditions = @(@{ property = 'department'; operator = 'eq'; value = 'x' }) } } } }
        @{ Case = 'a group kind it does not manage'; Body = @{ name = 'x'; groupType = 'm365'; rules = @{ users = @{ match = 'all'; conditions = @(@{ property = 'department'; operator = 'eq'; value = 'x' }) } } } }
        @{ Case = 'an id that is not a GUID'; Body = @{ GUID = 'nope'; name = 'x'; rules = @{ users = @{ match = 'all'; conditions = @(@{ property = 'department'; operator = 'eq'; value = 'x' }) } } } }
        @{ Case = 'an unknown property'; Body = @{ name = 'x'; rules = @{ users = @{ match = 'all'; conditions = @(@{ property = 'shoeSize'; operator = 'eq'; value = 'x' }) } } } }
        @{ Case = 'an audience that includes itself'; Body = @{ GUID = '11111111-1111-1111-1111-111111111111'; name = 'x'; rules = @{ users = @{ match = 'all'; conditions = @(@{ property = 'groupMember'; operator = 'in'; value = @('audience:11111111-1111-1111-1111-111111111111') }) } } } }
    ) {
        (Invoke-Endpoint 'AddAudienceTemplate' ([pscustomobject]$Body)).StatusCode | Should -Be 400
        Should -Invoke Add-CIPPAzDataTableEntity -Times 0 -Exactly
    }

    It 'refuses to change the name, group kind or role-assignable setting of a saved audience' -ForEach @(
        @{ Change = @{ name = 'Sales Team' }; Message = '*name cannot change*' }
        @{ Change = @{ name = 'sales' }; Message = '*name cannot change*' }
        @{ Change = @{ groupType = 'mailEnabledSecurity' }; Message = '*group kind cannot change*' }
        @{ Change = @{ roleAssignable = $true }; Message = '*role-assignable cannot change*' }
    ) {
        $Body = @{ GUID = $script:SalesId; name = 'Sales'; rules = @{ users = $script:SalesRule } }
        foreach ($Key in $Change.Keys) { $Body[$Key] = $Change[$Key] }
        $Response = Invoke-Endpoint 'AddAudienceTemplate' ([pscustomobject]$Body)
        $Response.StatusCode | Should -Be 400
        $Response.Body.Results | Should -BeLike $Message
        Should -Invoke Add-CIPPAzDataTableEntity -Times 0
    }

    It 'lets a saved audience gain rules for another member type' {
        $Body = [pscustomobject]@{ GUID = $script:SalesId; name = 'Sales'; rules = @{ users = $script:SalesRule; devices = @{ match = 'all'; conditions = @(@{ property = 'devices.isCompliant'; operator = 'eq'; value = $true }) } } }
        (Invoke-Endpoint 'AddAudienceTemplate' $Body).StatusCode | Should -Be 200
        ($script:Saved.JSON | ConvertFrom-Json).rules.devices.conditions[0].property | Should -Be 'devices.isCompliant'
    }

    It 'lists every rule property with its label, operators, licence and picker' {
        $Response = Invoke-Endpoint 'ListAudienceProperties' $null
        $Response.StatusCode | Should -Be 200
        @($Response.Body).Count | Should -Be (Get-CIPPAudiencePropertyCatalog).Catalog.Count
        $License = @($Response.Body).Where({ $_.name -eq 'license' })[0]
        $License.label | Should -Be 'Licenses'
        $License.operators | Should -Contain 'containsAny'
        $License.picker | Should -Be 'licenses'
        @($Response.Body).Where({ $_.name -eq 'riskLevel' })[0].licence | Should -Be 'Entra ID P2'
        $UserType = @($Response.Body).Where({ $_.name -eq 'userType' })[0]
        @($UserType.values.value) | Should -Be @('Member', 'Guest')
        $UserType.suggest | Should -BeFalse
        @($Response.Body).Where({ $_.name -eq 'department' })[0].suggest | Should -BeTrue
        $null -eq @($Response.Body).Where({ $_.name -eq 'department' })[0].values | Should -BeTrue
        # A one-value set is still a list, so the rule builder can offer it.
        $GroupTypes = @($Response.Body).Where({ $_.name -eq 'groups.groupTypes' })[0]
        , $GroupTypes.values | Should -BeOfType [object[]]
        $GroupTypes.values[0].value | Should -Be 'DynamicMembership'
        @($Response.Body).Where({ $_.name -eq 'groupMember' })[0].suggest | Should -BeTrue
    }

    It 'suggests the values a tenant uses, most used first, reading nested fields' {
        Mock New-CIPPDbRequest {
            [CIPP.CippJson]::ConvertFromJsonToDictionary('[{"id":"u1","onPremisesExtensionAttributes":{"extensionAttribute3":"Contractor"}},{"id":"u2","onPremisesExtensionAttributes":{"extensionAttribute3":"staff"}},{"id":"u3","onPremisesExtensionAttributes":{"extensionAttribute3":"Staff "}},{"id":"u4","onPremisesExtensionAttributes":{"extensionAttribute3":null}},{"id":"u5"}]', [string[]]$Fields)
        }
        $Response = Invoke-Endpoint 'ListAudiencePropertyValues' $null @{ tenantFilter = 'contoso.com'; property = 'extensionAttribute3' }
        $Response.StatusCode | Should -Be 200
        @($Response.Body.value) | Should -Be @('staff', 'Contractor')
        @($Response.Body.ForEach({ $_.count })) | Should -Be @(2, 1)
        Should -Invoke New-CIPPDbRequest -Times 1 -ParameterFilter { $Type -eq 'Users' -and "$Fields" -eq 'onPremisesExtensionAttributes.extensionAttribute3' -and $AsDictionary }
    }

    It 'suggests group names, searching as the technician types, with ties in alphabetical order' {
        Mock New-CIPPDbRequest {
            [CIPP.CippJson]::ConvertFromJsonToDictionary('[{"id":"g1","displayName":"Sales"},{"id":"g2","displayName":"Finance"},{"id":"g3","displayName":"Sales"},{"id":"g4","displayName":"Admins"},{"id":"g5","displayName":"Marketing Sales"}]', [string[]]$Fields)
        }
        $All = Invoke-Endpoint 'ListAudiencePropertyValues' $null @{ tenantFilter = 'contoso.com'; property = 'groupMember' }
        @($All.Body.value) | Should -Be @('Sales', 'Admins', 'Finance', 'Marketing Sales')
        Should -Invoke New-CIPPDbRequest -ParameterFilter { $Type -eq 'Groups' -and "$Fields" -eq 'displayName' }
        $Found = Invoke-Endpoint 'ListAudiencePropertyValues' $null @{ tenantFilter = 'contoso.com'; property = 'groupMember'; search = 'sAL' }
        @($Found.Body.value) | Should -Be @('Sales', 'Marketing Sales')
    }

    It 'answers 400 for <Case>' -ForEach @(
        @{ Case = 'no property'; Query = @{ tenantFilter = 'contoso.com' } }
        @{ Case = 'a property without suggestions'; Query = @{ tenantFilter = 'contoso.com'; property = 'userPrincipalName' } }
        @{ Case = 'an unknown property'; Query = @{ tenantFilter = 'contoso.com'; property = 'nope' } }
        @{ Case = 'all tenants'; Query = @{ tenantFilter = 'AllTenants'; property = 'department' } }
    ) {
        (Invoke-Endpoint 'ListAudiencePropertyValues' $null $Query).StatusCode | Should -Be 400
        Should -Invoke New-CIPPDbRequest -Times 0
    }

    It 'answers 500 when the cache read fails' {
        Mock New-CIPPDbRequest { throw 'table unavailable' }
        $Response = Invoke-Endpoint 'ListAudiencePropertyValues' $null @{ tenantFilter = 'contoso.com'; property = 'department' }
        $Response.StatusCode | Should -Be 500
        $Response.Body.Results | Should -BeLike '*table unavailable*'
    }

    It 'lists saved audiences, or one by id' {
        Save-Template '22222222-2222-2222-2222-222222222222' 'Admins' $script:SalesRule
        $Response = Invoke-Endpoint 'ListAudienceTemplates' $null
        $Response.StatusCode | Should -Be 200
        @($Response.Body.name) | Should -Be @('Admins', 'Sales')
        (Invoke-Endpoint 'ListAudienceTemplates' $null @{ id = 'nope' }).StatusCode | Should -Be 400
        # An audience imported from or saved to a community repository shows where it came from.
        $script:Rows[$script:SalesId] | Add-Member -NotePropertyMembers @{ Source = 'Org/audiences'; SHA = 'abc123' }
        $Listed = (Invoke-Endpoint 'ListAudienceTemplates' $null).Body
        ($Listed | Where-Object name -EQ 'Sales').source | Should -Be 'Org/audiences'
        ($Listed | Where-Object name -EQ 'Sales').isSynced | Should -BeTrue
        ($Listed | Where-Object name -EQ 'Admins').isSynced | Should -BeFalse
    }

    It 'deletes an unused audience, refuses one in use, and reports an unknown one as not found' {
        Save-Template '22222222-2222-2222-2222-222222222222' 'Uses sales' ([PSCustomObject]@{ match = 'all'; conditions = @([PSCustomObject]@{ property = 'groupMember'; operator = 'in'; value = @("audience:$script:SalesId") }) })
        $InUse = Invoke-Endpoint 'RemoveAudienceTemplate' $null @{ ID = $script:SalesId }
        $InUse.StatusCode | Should -Be 400
        $InUse.Body.Results | Should -BeLike '*Uses sales*'
        Mock Get-CIPPAzDataTableEntity {
            if ($TableName -eq 'AudienceTargets') { [PSCustomObject]@{ PartitionKey = 'customer-1'; RowKey = '22222222-2222-2222-2222-222222222222' } } else { @($script:Rows.Values) }
        }
        (Invoke-Endpoint 'RemoveAudienceTemplate' $null @{ ID = '22222222-2222-2222-2222-222222222222' }).StatusCode | Should -Be 200
        Should -Invoke Remove-CIPPAzDataTableEntity -Times 1 -Exactly -ParameterFilter { $Entity.PartitionKey -eq 'AudienceTemplate' }
        Should -Invoke Remove-CIPPAzDataTableEntity -Times 1 -Exactly -ParameterFilter { $TableName -eq 'AudienceTargets' -and @($Entity).PartitionKey -eq 'customer-1' }
        Should -Invoke Get-CIPPAzDataTableEntity -ParameterFilter { $TableName -eq 'AudienceTargets' -and $Filter -eq "RowKey eq '22222222-2222-2222-2222-222222222222'" }
        (Invoke-Endpoint 'RemoveAudienceTemplate' $null @{ ID = '33333333-3333-3333-3333-333333333333' }).StatusCode | Should -Be 404
    }

    It 'previews a saved audience with tenant variables filled in, and says why each user is in or out' {
        $Response = Invoke-Endpoint 'ExecAudiencePreview' ([pscustomobject]@{ tenantFilter = 'contoso.com'; audienceId = $script:SalesId })
        $Response.StatusCode | Should -Be 200
        $Users = $Response.Body.Sections.users
        $Users.Count | Should -Be 1
        $Users.Total | Should -Be 2
        $Response.Body.Results | Should -Be '1 of 2 users match.'
        @($Users.ConditionCounts) | Should -Be @(1)
        @($Users.Objects.userPrincipalName) | Should -Be @('jane@contoso.com', 'amy@contoso.com')
        @($Users.Objects[1].failed) | Should -Be @(0)
        $Response.Body.Sections.Contains('devices') | Should -BeFalse
    }

    It 'compares edited rules with what the saved rules match, changes first' {
        $Edited = [PSCustomObject]@{ match = 'all'; conditions = @([PSCustomObject]@{ property = 'department'; operator = 'eq'; value = 'IT' }) }
        $Response = Invoke-Endpoint 'ExecAudiencePreview' ([pscustomobject]@{ tenantFilter = 'contoso.com'; audienceId = $script:SalesId; rules = @{ users = $Edited } })
        $Response.StatusCode | Should -Be 200
        $Users = $Response.Body.Sections.users
        $Users.BeforeCount | Should -Be 1
        $Users.Joining | Should -Be 1
        $Users.Leaving | Should -Be 1
        @($Users.Objects.userPrincipalName) | Should -Be @('amy@contoso.com', 'jane@contoso.com')
        @($Users.Objects.member) | Should -Be @($true, $false)
        @($Users.Objects.before) | Should -Be @($false, $true)
        $Response.Body.Results | Should -Be 'users 1 -> 1 (+1 -1).'
    }

    It 'reports the members a section turned off while editing would remove, in a tenant with one user and one device' {
        Mock New-CIPPDbRequest {
            if ($Type -eq 'Users') { [CIPP.CippJson]::ConvertFromJsonToDictionary('[{"id":"u1","userPrincipalName":"jane@contoso.com","displayName":"Jane","department":"Sales"}]', [string[]]$Fields) }
            elseif ($Type -eq 'Devices') { [CIPP.CippJson]::ConvertFromJsonToDictionary('[{"id":"d1","displayName":"PC","operatingSystem":"Windows","isCompliant":true}]', [string[]]$Fields) }
        }
        $Devices = [PSCustomObject]@{ match = 'all'; conditions = @([PSCustomObject]@{ property = 'devices.isCompliant'; operator = 'eq'; value = $true }) }
        $Response = Invoke-Endpoint 'ExecAudiencePreview' ([pscustomobject]@{ tenantFilter = 'contoso.com'; audienceId = $script:SalesId; rules = @{ devices = $Devices } })
        $Response.StatusCode | Should -Be 200
        $Response.Body.Sections.users.Removed | Should -BeTrue
        $Response.Body.Sections.users.Leaving | Should -Be 1
        $Response.Body.Sections.devices.Joining | Should -Be 1
        $Response.Body.Sections.devices.BeforeCount | Should -Be 0
    }

    It 'previews an unsaved rule, and answers 400 or 404 for bad requests' {
        (Invoke-Endpoint 'ExecAudiencePreview' ([pscustomobject]@{ tenantFilter = 'contoso.com'; rules = @{ users = $script:SalesRule } })).Body.Sections.users.Count | Should -Be 1
        (Invoke-Endpoint 'ExecAudiencePreview' ([pscustomobject]@{ audienceId = $script:SalesId })).StatusCode | Should -Be 400
        (Invoke-Endpoint 'ExecAudiencePreview' ([pscustomobject]@{ tenantFilter = 'contoso.com' })).StatusCode | Should -Be 400
        (Invoke-Endpoint 'ExecAudiencePreview' ([pscustomobject]@{ tenantFilter = 'contoso.com'; audienceId = '44444444-4444-4444-4444-444444444444' })).StatusCode | Should -Be 404
        (Invoke-Endpoint 'ExecAudiencePreview' ([pscustomobject]@{ tenantFilter = 'contoso.com'; rules = @{ users = [PSCustomObject]@{ match = 'all'; conditions = @([PSCustomObject]@{ property = 'x'; operator = 'eq'; value = 'y' }) } } })).StatusCode | Should -Be 400
    }

    It 'saves users to always include and the group''s owners, checking the owner rules' {
        $Owners = [PSCustomObject]@{ match = 'all'; conditions = @([PSCustomObject]@{ property = 'department'; operator = 'eq'; value = 'IT' }) }
        $Response = Invoke-Endpoint 'AddAudienceTemplate' ([pscustomobject]@{ name = 'Break glass'; rules = @{}; alwaysInclude = @(@{ label = 'bg@%defaultdomain%'; value = 'bg@%defaultdomain%' }, ' '); ownerList = @('Jane'); ownerRules = $Owners })
        $Response.StatusCode | Should -Be 200
        $Saved = $script:Saved.JSON | ConvertFrom-Json
        @($Saved.alwaysInclude) | Should -Be @('bg@%defaultdomain%')
        @($Saved.ownerList) | Should -Be @('Jane')
        $Saved.ownerRules.conditions[0].value | Should -Be 'IT'
        $Saved.rules.users | Should -BeNullOrEmpty
        $Bad = [PSCustomObject]@{ match = 'all'; conditions = @([PSCustomObject]@{ property = 'nope'; operator = 'eq'; value = 'x' }) }
        (Invoke-Endpoint 'AddAudienceTemplate' ([pscustomobject]@{ name = 'Bad'; rules = @{ users = $script:SalesRule }; ownerRules = $Bad })).StatusCode | Should -Be 400
        (Invoke-Endpoint 'AddAudienceTemplate' ([pscustomobject]@{ name = 'Empty'; rules = @{}; alwaysInclude = @(' ') })).StatusCode | Should -Be 400
        $TooMany = Invoke-Endpoint 'AddAudienceTemplate' ([pscustomobject]@{ name = 'Owners'; rules = @{ users = $script:SalesRule }; ownerList = @(foreach ($i in 1..101) { "o$i@contoso.com" }) })
        $TooMany.StatusCode | Should -Be 400
        $TooMany.Body.Results | Should -Be 'A group can have at most 100 owners.'
    }

    It 'previews always-included users as members, and the owners section' {
        $IT = [PSCustomObject]@{ match = 'all'; conditions = @([PSCustomObject]@{ property = 'department'; operator = 'eq'; value = 'IT' }) }
        $Response = Invoke-Endpoint 'ExecAudiencePreview' ([pscustomobject]@{ tenantFilter = 'contoso.com'; rules = @{ users = $IT }; alwaysInclude = @(@{ value = 'Jane' }); ownerList = @('amy@contoso.com') })
        $Response.StatusCode | Should -Be 200
        $Response.Body.Sections.users.Count | Should -Be 2
        @($Response.Body.Sections.users.Objects.Where({ $_.pinned }).displayName) | Should -Be @('Jane')
        $Response.Body.Sections.owners.Count | Should -Be 1
        $Response.Body.Results | Should -Be '2 of 2 users, 1 of 2 owners match.'
    }

    It 'lists the groups audiences manage, for a tenant or every tenant, leaving out claims, unknown tenants and deleted audiences' {
        Mock Get-CIPPAudienceTarget { [PSCustomObject]@{ PartitionKey = 'customer-1'; RowKey = $script:SalesId; GroupId = 'g1'; Kind = 'security' } }
        $Response = Invoke-Endpoint 'ListAudienceTargets' $null @{ tenantFilter = 'contoso.com' }
        $Response.StatusCode | Should -Be 200
        $Response.Body[0].GroupId | Should -Be 'g1'
        $Response.Body[0].Audience | Should -Be 'Sales'
        $Response.Body[0].Tenant | Should -Be 'contoso.com'
        Mock Get-CIPPAzDataTableEntity {
            if ($TableName -eq 'AudienceTargets') {
                [PSCustomObject]@{ PartitionKey = 'customer-1'; RowKey = $script:SalesId; GroupId = 'g1' }
                [PSCustomObject]@{ PartitionKey = 'customer-1'; RowKey = 'claim'; GroupId = '' }
                [PSCustomObject]@{ PartitionKey = 'customer-9'; RowKey = $script:SalesId; GroupId = 'g9' }
                [PSCustomObject]@{ PartitionKey = 'customer-1'; RowKey = '44444444-4444-4444-4444-444444444444'; GroupId = 'g4' }
            } else { @($script:Rows.Values) }
        }
        @((Invoke-Endpoint 'ListAudienceTargets' $null @{ tenantFilter = 'AllTenants' }).Body.GroupId) | Should -Be @('g1')
    }
}
