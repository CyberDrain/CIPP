# Every audience property against a fixture tenant that has rows in every cache type a rule can read: each property with
# its operators, rules mixing caches, membership before and after the cached data changes, and the error paths of every
# cache type (never collected, old, collected empty, licence missing, licence lookup failing, no data).

BeforeDiscovery {
    $RepoRoot = Split-Path -Parent (Split-Path -Parent (Split-Path -Parent $PSCommandPath))
    . (Join-Path $RepoRoot 'Modules/CIPPCore/Public/Baselines/Get-CIPPAudiencePropertyCatalog.ps1')
    $Definitions = Get-CIPPAudiencePropertyCatalog
    # Every plain text property of the Users cache gets the same values in the fixture, so it gets the same cases.
    $script:TextProperties = @($Definitions.Catalog.Keys | Where-Object { $Definitions.Catalog[$_].Kind -eq 'string' -and $Definitions.Catalog[$_].Source -eq 'Users' } | Sort-Object)
    $script:TextCases = foreach ($P in $script:TextProperties) {
        @{ P = $P; O = 'eq'; V = "$P-a"; E = @('u1') }
        @{ P = $P; O = 'ne'; V = "$P-a"; E = @('u2', 'u3', 'u4') }
        @{ P = $P; O = 'in'; V = @("$P-a", "$P-b"); E = @('u1', 'u2') }
        @{ P = $P; O = 'notIn'; V = @("$P-a"); E = @('u2', 'u3', 'u4') }
        @{ P = $P; O = 'startsWith'; V = "$P-a"; E = @('u1', 'u4') }
        @{ P = $P; O = 'notStartsWith'; V = "$P-a"; E = @('u2', 'u3') }
        @{ P = $P; O = 'contains'; V = '-EXTRA'; E = @('u4') }
        @{ P = $P; O = 'notContains'; V = '-EXTRA'; E = @('u1', 'u2', 'u3') }
        @{ P = $P; O = 'exists'; V = $null; E = @('u1', 'u2', 'u4') }
        @{ P = $P; O = 'notExists'; V = $null; E = @('u3') }
    }
    $script:Sources = @($Definitions.Sources.Keys | Sort-Object)
}

BeforeAll {
    $RepoRoot = Split-Path -Parent (Split-Path -Parent (Split-Path -Parent $PSCommandPath))
    Add-Type -Path (Join-Path $RepoRoot 'Shared/CIPPSharp/bin/CIPPSharp.dll')
    foreach ($Name in 'Get-CIPPAudiencePropertyCatalog', 'Invoke-CIPPAudienceEvaluation', 'Resolve-CIPPAudienceNode', 'Get-CIPPAudienceGroupMember') {
        . (Join-Path $RepoRoot "Modules/CIPPCore/Public/Baselines/$Name.ps1")
    }
    function New-CIPPDbRequest { param($TenantFilter, $Type, $Fields, [switch]$AsDictionary) }
    function Get-CIPPDbItem { param($TenantFilter, $Partition, $Type, [switch]$CountsOnly) }
    function Get-Tenants { param($TenantFilter) [PSCustomObject]@{ defaultDomainName = 'contoso.com' } }
    function Test-CIPPStandardLicense { param($StandardName, $TenantFilter, $Preset, [switch]$SkipLog) }
    function Get-CIPPTenantCapabilities { param($TenantFilter) }

    $script:GA = '62e90394-69f5-4237-9190-012177145e10'
    $script:Reader = '88d8e3e3-8f55-4a1e-953a-9b9898b8876b'
    # Four users: u1 and u2 have every value, u3 has none, u4 has values that only match prefixes and contains.
    function New-Fixture {
        $Definitions = Get-CIPPAudiencePropertyCatalog
        $Text = @($Definitions.Catalog.Keys | Where-Object { $Definitions.Catalog[$_].Kind -eq 'string' -and $Definitions.Catalog[$_].Source -eq 'Users' })
        $Users = foreach ($Id in 'u1', 'u2', 'u3', 'u4') {
            $U = [ordered]@{ id = $Id }
            foreach ($P in $Text) {
                $Path = $Definitions.Catalog[$P].Path
                $Value = switch ($Id) { 'u1' { "$P-a" } 'u2' { "$P-b" } 'u4' { "$P-a-extra" } }
                if ($null -eq $Value) { continue }
                $Parts = $Path.Split('.')
                $Node = $U
                for ($k = 0; $k -lt $Parts.Count - 1; $k++) { $Node[$Parts[$k]] ??= [ordered]@{}; $Node = $Node[$Parts[$k]] }
                $Node[$Parts[-1]] = $Value
            }
            if ($Id -ne 'u3') { $U.userPrincipalName ??= "$Id@contoso.com" }
            switch ($Id) {
                'u1' { $U.accountEnabled = $true; $U.onPremisesSyncEnabled = $true; $Days = 200; $U.assignedLicenses = @(@{ skuId = 's1' }); $U.assignedPlans = @(@{ servicePlanId = 'p1'; capabilityStatus = 'Enabled' }, @{ servicePlanId = 'p2'; capabilityStatus = 'Deleted' }); $U.proxyAddresses = @('smtp:u1@contoso.com', 'SMTP:jane@contoso.com') }
                'u2' { $U.accountEnabled = $false; $U.onPremisesSyncEnabled = $false; $Days = 10; $U.assignedLicenses = @(@{ skuId = 's1' }, @{ skuId = 's2' }); $U.assignedPlans = @(@{ servicePlanId = 'p1'; capabilityStatus = 'Warning' }, @{ servicePlanId = 'p2'; capabilityStatus = 'Enabled' }); $U.proxyAddresses = @('SMTP:bob@contoso.com') }
                'u3' { $U.accountEnabled = $true; $Days = $null; $U.assignedLicenses = @(); $U.proxyAddresses = @() }
                'u4' { $Days = 400; $U.assignedLicenses = @(@{ skuId = 's3' }); $U.proxyAddresses = @() }
            }
            if ($Days) {
                $When = [datetime]::UtcNow.AddDays(-$Days)
                $U.createdDateTime = $When; $U.lastPasswordChangeDateTime = $When; $U.employeeHireDate = $When; $U.onPremisesLastSyncDateTime = $When
                $U.signInActivity = @{ lastSignInDateTime = $When; lastSuccessfulSignInDateTime = $When }
            }
            [PSCustomObject]$U
        }
        @{
            Users                    = @($Users)
            MFAState                 = @(
                [PSCustomObject]@{ ID = 'u1'; MFARegistration = $true; MFACapable = $true; PerUser = 'enforced' }
                [PSCustomObject]@{ ID = 'u2'; MFARegistration = $false; MFACapable = $false; PerUser = 'disabled' }
                [PSCustomObject]@{ ID = 'u3'; MFARegistration = $null; MFACapable = $null }
            )
            UserRegistrationDetails  = @(
                [PSCustomObject]@{ id = 'u1'; methodsRegistered = @('microsoftAuthenticatorPush') }
                [PSCustomObject]@{ id = 'u2'; methodsRegistered = @('mobilePhone', 'fido2SecurityKey') }
                [PSCustomObject]@{ id = 'u3'; methodsRegistered = @() }
            )
            RiskyUsers               = @(
                [PSCustomObject]@{ id = 'u1'; riskLevel = 'high'; riskState = 'atRisk' }
                [PSCustomObject]@{ id = 'u2'; riskLevel = 'low'; riskState = 'remediated' }
            )
            Mailboxes                = @(
                [PSCustomObject]@{ ExternalDirectoryObjectId = 'u1'; recipientTypeDetails = 'UserMailbox'; HiddenFromAddressListsEnabled = $false; LitigationHoldEnabled = $true; ArchiveEnabled = $true; AuditEnabled = $true; ForwardingSmtpAddress = 'out@fabrikam.com'; InternalForwardingAddress = ''; RetentionPolicy = 'Default MRM Policy' }
                [PSCustomObject]@{ ExternalDirectoryObjectId = 'u2'; recipientTypeDetails = 'SharedMailbox'; HiddenFromAddressListsEnabled = $true; LitigationHoldEnabled = $false; ArchiveEnabled = $false; AuditEnabled = $true; ForwardingSmtpAddress = ''; InternalForwardingAddress = 'Bob'; RetentionPolicy = 'Shared 7 years' }
            )
            Roles                    = @(
                [PSCustomObject]@{ roleTemplateId = $script:GA; members = @(@{ id = 'u1' }, @{ id = 'g-role' }, @{ id = 'sp1' }) }
                [PSCustomObject]@{ roleTemplateId = $script:Reader; members = @(@{ id = 'u2' }) }
            )
            RoleEligibilitySchedules = @(
                [PSCustomObject]@{ principalId = 'u2'; roleDefinitionId = $script:GA }
                [PSCustomObject]@{ principalId = 'g-role'; roleDefinitionId = $script:Reader }
            )
            ManagedDevices           = @(
                [PSCustomObject]@{ userId = 'u1'; azureADDeviceId = 'dd1'; operatingSystem = 'Windows'; complianceState = 'compliant'; ownerType = 'company'; manufacturer = 'Microsoft'; model = 'Surface Laptop 5'; userPrincipalName = 'jane@contoso.com'; deviceEnrollmentType = 'windowsAzureADJoin'; lastSyncDateTime = [datetime]::UtcNow.AddDays(-1) }
                [PSCustomObject]@{ userId = 'u1'; azureADDeviceId = 'dd2'; operatingSystem = 'iOS'; complianceState = 'noncompliant'; ownerType = 'personal'; manufacturer = 'Apple'; model = 'iPhone 15'; userPrincipalName = 'jane@contoso.com'; deviceEnrollmentType = 'userEnrollment'; lastSyncDateTime = [datetime]::UtcNow.AddDays(-30) }
                [PSCustomObject]@{ userId = 'u2'; azureADDeviceId = 'dd-other'; operatingSystem = 'Android'; complianceState = 'compliant'; ownerType = 'company' }
                # An older Intune record of device1: the newest sync wins.
                [PSCustomObject]@{ azureADDeviceId = 'dd1'; manufacturer = 'Old record'; lastSyncDateTime = [datetime]::UtcNow.AddDays(-60) }
            )
            # device1 and device2 have Intune records (dd1, dd2); device3 has none.
            Devices                  = @(
                [PSCustomObject]@{ id = 'device1'; deviceId = 'dd1'; displayName = 'LAPTOP-1'; operatingSystem = 'Windows'; operatingSystemVersion = '10.0.22631'; trustType = 'AzureAd'; accountEnabled = $true; isManaged = $true; isCompliant = $true; approximateLastSignInDateTime = [datetime]::UtcNow.AddDays(-10); enrollmentProfileName = 'Autopilot'; managementType = 'MDM'; physicalIds = @('[ZTDID]:abc', '[OrderId]:Sales') }
                [PSCustomObject]@{ id = 'device2'; deviceId = 'dd2'; displayName = 'IPHONE-1'; operatingSystem = 'iOS'; operatingSystemVersion = '17.2'; trustType = 'Workplace'; accountEnabled = $true; isManaged = $true; isCompliant = $false; approximateLastSignInDateTime = [datetime]::UtcNow.AddDays(-200); physicalIds = @() }
                [PSCustomObject]@{ id = 'device3'; deviceId = 'dd9'; displayName = 'OLD-PC'; operatingSystem = 'Windows'; operatingSystemVersion = '6.3'; trustType = 'ServerAd'; accountEnabled = $false; isManaged = $false; onPremisesSyncEnabled = $true; approximateLastSignInDateTime = [datetime]::UtcNow.AddDays(-400); physicalIds = @('[OrderId]:Kiosk') }
            )
            Groups                   = @(
                [PSCustomObject]@{ id = 'g1'; displayName = 'Staff'; securityEnabled = $true; mailEnabled = $false; isAssignableToRole = $false; createdDateTime = [datetime]::UtcNow.AddDays(-400); groupTypes = @(); members = @(@{ id = 'u1' }, @{ id = 'g2' }, @{ id = 'device1' }, @{ id = 'g-nested' }); owners = @(@{ id = 'u3' }) }
                [PSCustomObject]@{ id = 'g2'; displayName = 'Sales'; mail = 'sales@contoso.com'; visibility = 'Private'; securityEnabled = $false; mailEnabled = $true; createdDateTime = [datetime]::UtcNow.AddDays(-10); groupTypes = @('Unified'); members = @(@{ id = 'u2' }); owners = @(@{ id = 'u3' }, @{ id = 'u4' }) }
                [PSCustomObject]@{ id = 'g-role'; displayName = 'Admins'; securityEnabled = $true; isAssignableToRole = $true; createdDateTime = [datetime]::UtcNow.AddDays(-100); groupTypes = @(); members = @(@{ id = 'u4' }) }
                [PSCustomObject]@{ id = 'g-dynamic'; displayName = 'Everyone'; visibility = 'Public'; securityEnabled = $true; onPremisesSyncEnabled = $true; createdDateTime = [datetime]::UtcNow.AddDays(-5); groupTypes = @('DynamicMembership'); members = @() }
                [PSCustomObject]@{ id = 'g-nested'; displayName = 'Nested'; securityEnabled = $true; createdDateTime = [datetime]::UtcNow.AddDays(-2); groupTypes = @(); members = @() }
            )
        }
    }
    function Rule($Conditions, $Match = 'all') { [PSCustomObject]@{ match = $Match; conditions = @($Conditions) } }
    function Cond($Property, $Operator, $Value) { [PSCustomObject]@{ property = $Property; operator = $Operator; value = $Value } }
    function Get-MemberId($Rule, $ObjectType = 'users') { @((Invoke-CIPPAudienceEvaluation -TenantFilter 'contoso.com' -Rule $Rule -ObjectType $ObjectType).MemberIds | Sort-Object) }
}

Describe 'Audience properties against every cache type' {
    BeforeEach {
        $script:Fixture = New-Fixture
        $script:Counts = @{}
        $script:Licensed = @('Entra', 'EntraP2', 'PIM', 'Intune', 'Exchange')
        # Rows come back through the real field projection and dictionary read, as the cache returns them.
        Mock New-CIPPDbRequest { foreach ($Row in $script:Fixture[$Type]) { [CIPP.CippJson]::ConvertFromJsonToDictionary([CIPP.CippJson]::ToJson($Row, 10), [string[]]$Fields) } }
        Mock Get-CIPPDbItem {
            if ($script:Counts.ContainsKey($Type)) { $script:Counts[$Type] } else { [PSCustomObject]@{ DataCount = @($script:Fixture[$Type]).Count; Timestamp = [datetimeoffset]::UtcNow.AddHours(-1) } }
        }
        Mock Test-CIPPStandardLicense { $Preset -in $script:Licensed }
        Mock Get-CIPPTenantCapabilities { [PSCustomObject]@{} }
    }

    It 'has a case for every property in the catalog' {
        $Catalog = (Get-CIPPAudiencePropertyCatalog).Catalog
        $Text = @($Catalog.Keys | Where-Object { $Catalog[$_].Kind -eq 'string' -and $Catalog[$_].Source -eq 'Users' })
        $Tested = $Text + @($Catalog.Keys | Where-Object { $_ -like 'devices.*' -or $_ -like 'groups.*' }) + @('accountEnabled', 'onPremisesSyncEnabled', 'createdDateTime', 'lastPasswordChangeDateTime', 'lastSignIn', 'lastSuccessfulSignIn',
            'license', 'servicePlan', 'proxyAddresses', 'mfaRegistered', 'mfaCapable', 'mfaMethods', 'riskLevel', 'riskState', 'mailboxType', 'adminRole',
            'eligibleAdminRole', 'deviceOperatingSystem', 'deviceCompliance', 'groupMember', 'employeeHireDate',
            'onPremisesLastSyncDateTime', 'mailboxHiddenFromAddressListsEnabled', 'mailboxLitigationHoldEnabled', 'mailboxArchiveEnabled', 'mailboxAuditEnabled',
            'mailboxForwardingSmtpAddress', 'mailboxInternalForwardingAddress', 'mailboxRetentionPolicy')
        $Missing = @((Get-CIPPAudiencePropertyCatalog).Catalog.Keys | Where-Object { $_ -notin $Tested })
        $Missing | Should -BeNullOrEmpty -Because 'a new property needs cases here'
        foreach ($Name in $Catalog.Keys) {
            $Catalog[$Name].Label | Should -Not -BeExactly $Name -Because "$Name needs a label for the rule builder"
            $Catalog[$Name].Category | Should -Not -BeNullOrEmpty -Because "$Name needs a category"
        }
    }

    It 'text property <P> <O> <V>' -ForEach $script:TextCases {
        Get-MemberId (Rule @(Cond $P $O $V)) | Should -Be $E
    }

    It '<P> <O> <V>' -ForEach @(
        @{ P = 'accountEnabled'; O = 'eq'; V = $true; E = @('u1', 'u3') }
        @{ P = 'accountEnabled'; O = 'eq'; V = $false; E = @('u2') }
        @{ P = 'onPremisesSyncEnabled'; O = 'eq'; V = 'true'; E = @('u1') }
        @{ P = 'onPremisesSyncEnabled'; O = 'eq'; V = $false; E = @('u2', 'u3', 'u4') }
        @{ P = 'createdDateTime'; O = 'olderThan'; V = 'P90D'; E = @('u1', 'u4') }
        @{ P = 'createdDateTime'; O = 'newerThan'; V = 'P30D'; E = @('u2') }
        @{ P = 'lastPasswordChangeDateTime'; O = 'notExists'; V = $null; E = @('u3') }
        @{ P = 'lastSignIn'; O = 'olderThan'; V = 'P1Y'; E = @('u4') }
        @{ P = 'lastSignIn'; O = 'exists'; V = $null; E = @('u1', 'u2', 'u4') }
        @{ P = 'lastSuccessfulSignIn'; O = 'newerThan'; V = 'P90D'; E = @('u2') }
        @{ P = 'license'; O = 'containsAny'; V = @('s2', 's3'); E = @('u2', 'u4') }
        @{ P = 'license'; O = 'containsNone'; V = @('s2', 's3'); E = @('u1', 'u3') }
        @{ P = 'license'; O = 'containsAll'; V = @('s1', 's2'); E = @('u2') }
        @{ P = 'license'; O = 'isEmpty'; V = $null; E = @('u3') }
        @{ P = 'license'; O = 'notEmpty'; V = $null; E = @('u1', 'u2', 'u4') }
        @{ P = 'servicePlan'; O = 'containsAny'; V = @('p2'); E = @('u2') }
        @{ P = 'servicePlan'; O = 'containsNone'; V = @('p2'); E = @('u1', 'u3', 'u4') }
        @{ P = 'servicePlan'; O = 'containsAll'; V = @('p1', 'p2'); E = @('u2') }
        @{ P = 'servicePlan'; O = 'notEmpty'; V = $null; E = @('u1', 'u2') }
        @{ P = 'proxyAddresses'; O = 'containsAny'; V = @('smtp:JANE@contoso.com'); E = @('u1') }
        @{ P = 'proxyAddresses'; O = 'isEmpty'; V = $null; E = @('u3', 'u4') }
        @{ P = 'mfaRegistered'; O = 'eq'; V = $true; E = @('u1') }
        @{ P = 'mfaRegistered'; O = 'eq'; V = $false; E = @('u2', 'u3', 'u4') }
        @{ P = 'mfaCapable'; O = 'eq'; V = $false; E = @('u2', 'u3', 'u4') }
        @{ P = 'mfaMethods'; O = 'containsAny'; V = @('fido2SecurityKey'); E = @('u2') }
        @{ P = 'mfaMethods'; O = 'containsAll'; V = @('mobilePhone', 'fido2SecurityKey'); E = @('u2') }
        @{ P = 'mfaMethods'; O = 'isEmpty'; V = $null; E = @('u3', 'u4') }
        @{ P = 'riskLevel'; O = 'in'; V = @('high', 'medium'); E = @('u1') }
        @{ P = 'riskLevel'; O = 'eq'; V = 'none'; E = @('u3', 'u4') }
        @{ P = 'riskLevel'; O = 'exists'; V = $null; E = @('u1', 'u2') }
        @{ P = 'riskState'; O = 'ne'; V = 'atRisk'; E = @('u2', 'u3', 'u4') }
        @{ P = 'mailboxType'; O = 'eq'; V = 'SharedMailbox'; E = @('u2') }
        @{ P = 'mailboxType'; O = 'notExists'; V = $null; E = @('u3', 'u4') }
        @{ P = 'employeeHireDate'; O = 'newerThan'; V = 'P30D'; E = @('u2') }
        @{ P = 'onPremisesLastSyncDateTime'; O = 'olderThan'; V = 'P1Y'; E = @('u4') }
        @{ P = 'mailboxHiddenFromAddressListsEnabled'; O = 'eq'; V = $true; E = @('u2') }
        @{ P = 'mailboxLitigationHoldEnabled'; O = 'eq'; V = $true; E = @('u1') }
        @{ P = 'mailboxArchiveEnabled'; O = 'eq'; V = $false; E = @('u2') }
        @{ P = 'mailboxAuditEnabled'; O = 'eq'; V = $true; E = @('u1', 'u2') }
        @{ P = 'mailboxForwardingSmtpAddress'; O = 'exists'; V = $null; E = @('u1') }
        @{ P = 'mailboxInternalForwardingAddress'; O = 'notExists'; V = $null; E = @('u1', 'u3', 'u4') }
        @{ P = 'mailboxRetentionPolicy'; O = 'notStartsWith'; V = 'Default'; E = @('u2', 'u3', 'u4') }
        @{ P = 'adminRole'; O = 'containsAny'; V = @('62e90394-69f5-4237-9190-012177145e10'); E = @('u1', 'u4') }
        @{ P = 'adminRole'; O = 'isEmpty'; V = $null; E = @('u3') }
        @{ P = 'adminRole'; O = 'containsAll'; V = @('62e90394-69f5-4237-9190-012177145e10', '88d8e3e3-8f55-4a1e-953a-9b9898b8876b'); E = @() }
        @{ P = 'eligibleAdminRole'; O = 'containsAny'; V = @('62e90394-69f5-4237-9190-012177145e10'); E = @('u2') }
        @{ P = 'eligibleAdminRole'; O = 'containsAny'; V = @('88d8e3e3-8f55-4a1e-953a-9b9898b8876b'); E = @('u4') }
        @{ P = 'deviceOperatingSystem'; O = 'containsAny'; V = @('iOS'); E = @('u1') }
        @{ P = 'deviceOperatingSystem'; O = 'containsNone'; V = @('iOS'); E = @('u2', 'u3', 'u4') }
        @{ P = 'deviceOperatingSystem'; O = 'isEmpty'; V = $null; E = @('u3', 'u4') }
        @{ P = 'deviceCompliance'; O = 'containsAny'; V = @('noncompliant'); E = @('u1') }
        @{ P = 'deviceCompliance'; O = 'containsAll'; V = @('compliant'); E = @('u1', 'u2') }
        @{ P = 'groupMember'; O = 'in'; V = @('g1'); E = @('u1', 'u2') }
        @{ P = 'groupMember'; O = 'notIn'; V = @('g2'); E = @('u1', 'u3', 'u4') }
    ) {
        Get-MemberId (Rule @(Cond $P $O $V)) | Should -Be $E
    }

    It 'combines caches: <Case>' -ForEach @(
        @{ Case = 'licensed and not MFA registered'; Match = 'all'; Conditions = @(@{ p = 'license'; o = 'notEmpty' }, @{ p = 'mfaRegistered'; o = 'eq'; v = $false }); E = @('u2', 'u4') }
        @{ Case = 'risky or an admin'; Match = 'any'; Conditions = @(@{ p = 'riskLevel'; o = 'in'; v = @('high') }, @{ p = 'adminRole'; o = 'notEmpty' }); E = @('u1', 'u2', 'u4') }
        @{ Case = 'in group g1 with a shared mailbox'; Match = 'all'; Conditions = @(@{ p = 'groupMember'; o = 'in'; v = @('g1') }, @{ p = 'mailboxType'; o = 'eq'; v = 'SharedMailbox' }); E = @('u2') }
        @{ Case = 'enabled, no device, not eligible for any role'; Match = 'all'; Conditions = @(@{ p = 'accountEnabled'; o = 'eq'; v = $true }, @{ p = 'deviceOperatingSystem'; o = 'isEmpty' }, @{ p = 'eligibleAdminRole'; o = 'isEmpty' }); E = @('u3') }
    ) {
        $Rule = Rule @(foreach ($C in $Conditions) { Cond $C.p $C.o $C.v }) $Match
        Get-MemberId $Rule | Should -Be $E
    }

    It 'devices: <P> <O> <V>' -ForEach @(
        @{ P = 'devices.displayName'; O = 'eq'; V = 'laptop-1'; E = @('device1') }
        @{ P = 'devices.operatingSystem'; O = 'eq'; V = 'Windows'; E = @('device1', 'device3') }
        @{ P = 'devices.operatingSystemVersion'; O = 'startsWith'; V = '10.'; E = @('device1') }
        @{ P = 'devices.trustType'; O = 'eq'; V = 'AzureAd'; E = @('device1') }
        @{ P = 'devices.enrollmentProfileName'; O = 'exists'; V = $null; E = @('device1') }
        @{ P = 'devices.managementType'; O = 'eq'; V = 'MDM'; E = @('device1') }
        @{ P = 'devices.accountEnabled'; O = 'eq'; V = $false; E = @('device3') }
        @{ P = 'devices.isManaged'; O = 'eq'; V = $true; E = @('device1', 'device2') }
        @{ P = 'devices.isCompliant'; O = 'eq'; V = $true; E = @('device1') }
        @{ P = 'devices.isCompliant'; O = 'eq'; V = $false; E = @('device2', 'device3') }
        @{ P = 'devices.isManaged'; O = 'eq'; V = $false; E = @('device3') }
        @{ P = 'devices.onPremisesSyncEnabled'; O = 'eq'; V = $true; E = @('device3') }
        @{ P = 'devices.lastSignIn'; O = 'olderThan'; V = 'P90D'; E = @('device2', 'device3') }
        @{ P = 'devices.groupTag'; O = 'eq'; V = 'Sales'; E = @('device1') }
        @{ P = 'devices.groupTag'; O = 'notExists'; V = $null; E = @('device2') }
        @{ P = 'devices.ownerType'; O = 'eq'; V = 'personal'; E = @('device2') }
        @{ P = 'devices.manufacturer'; O = 'eq'; V = 'Apple'; E = @('device2') }
        @{ P = 'devices.manufacturer'; O = 'eq'; V = 'Microsoft'; E = @('device1') }
        @{ P = 'devices.manufacturer'; O = 'notExists'; V = $null; E = @('device3') }
        @{ P = 'devices.model'; O = 'contains'; V = 'surface'; E = @('device1') }
        @{ P = 'devices.userPrincipalName'; O = 'eq'; V = 'jane@contoso.com'; E = @('device1', 'device2') }
        @{ P = 'devices.complianceState'; O = 'eq'; V = 'noncompliant'; E = @('device2') }
        @{ P = 'devices.deviceEnrollmentType'; O = 'eq'; V = 'windowsAzureADJoin'; E = @('device1') }
        @{ P = 'devices.lastSyncDateTime'; O = 'newerThan'; V = 'P7D'; E = @('device1') }
        @{ P = 'groupMember'; O = 'in'; V = @('g1'); E = @('device1') }
        @{ P = 'groupMember'; O = 'notIn'; V = @('g1'); E = @('device2', 'device3') }
    ) {
        Get-MemberId (Rule @(Cond $P $O $V)) 'devices' | Should -Be @($E | Sort-Object)
    }

    It 'groups: <P> <O> <V>' -ForEach @(
        # Only plain security groups can be members: the Microsoft 365 group g2 is never matched.
        @{ P = 'groups.displayName'; O = 'eq'; V = 'Sales'; E = @() }
        @{ P = 'groups.displayName'; O = 'eq'; V = 'Nested'; E = @('g-nested') }
        @{ P = 'groups.mail'; O = 'notExists'; V = $null; E = @('g1', 'g-role', 'g-dynamic', 'g-nested') }
        @{ P = 'groups.visibility'; O = 'eq'; V = 'Public'; E = @('g-dynamic') }
        @{ P = 'groups.isAssignableToRole'; O = 'eq'; V = $true; E = @('g-role') }
        @{ P = 'groups.isAssignableToRole'; O = 'eq'; V = $false; E = @('g1', 'g-dynamic', 'g-nested') }
        @{ P = 'groups.onPremisesSyncEnabled'; O = 'eq'; V = $true; E = @('g-dynamic') }
        @{ P = 'groups.groupTypes'; O = 'containsAny'; V = @('DynamicMembership'); E = @('g-dynamic') }
        @{ P = 'groups.groupTypes'; O = 'isEmpty'; V = $null; E = @('g1', 'g-role', 'g-nested') }
        @{ P = 'groups.createdDateTime'; O = 'newerThan'; V = 'P30D'; E = @('g-dynamic', 'g-nested') }
        @{ P = 'groupMember'; O = 'in'; V = @('g1'); E = @('g-nested') }
        @{ P = 'groupMember'; O = 'directIn'; V = @('g1'); E = @('g-nested') }
        # A dynamic group cannot hold groups, so it is not refused in a groups section.
        @{ P = 'groupMember'; O = 'in'; V = @('g-dynamic'); E = @() }
    ) {
        Get-MemberId (Rule @(Cond $P $O $V)) 'groups' | Should -Be @($E | Sort-Object)
    }

    It 'group membership: <O> <V>' -ForEach @(
        @{ O = 'inAll'; V = @('g1', 'g2'); E = @('u2') }
        @{ O = 'directIn'; V = @('g1'); E = @('u1') }
        @{ O = 'ownerOf'; V = @('g2'); E = @('u3', 'u4') }
        @{ O = 'notOwnerOf'; V = @('g1'); E = @('u1', 'u2', 'u4') }
        @{ O = 'inAll'; V = @('g1', 'audience:sales'); E = @('u2') }
    ) {
        $Audiences = @{ sales = (Rule @(Cond 'groupMember' 'in' @('g2'))) }
        @((Invoke-CIPPAudienceEvaluation -TenantFilter 'contoso.com' -Rule (Rule @(Cond 'groupMember' $O $V)) -Audiences $Audiences).MemberIds | Sort-Object) | Should -Be @($E | Sort-Object)
    }

    It 'refuses an owner condition on an audience, and a direct-member condition on a dynamic group' {
        { Invoke-CIPPAudienceEvaluation -Rule (Rule @(Cond 'groupMember' 'ownerOf' @('audience:sales'))) -Audiences @{ sales = (Rule @(Cond 'groupMember' 'in' @('g2'))) } -ValidateOnly } |
            Should -Throw -ExceptionType ([System.ArgumentException]) -ExpectedMessage '*no owners*'
        { Get-MemberId (Rule @(Cond 'groupMember' 'directIn' @('g-dynamic'))) } | Should -Throw -ExceptionType ([System.ArgumentException]) -ExpectedMessage '*dynamic group*'
    }

    It 'reads Intune only for a device rule that needs it, and names devices by their display name' {
        $Result = Invoke-CIPPAudienceEvaluation -TenantFilter 'contoso.com' -Rule (Rule @(Cond 'devices.operatingSystem' 'eq' 'iOS')) -ObjectType 'devices' -Breakdown
        @($Result.MemberNames) | Should -Be @('IPHONE-1')
        $Result.Objects[0].operatingSystem | Should -Be 'iOS'
        Should -Invoke New-CIPPDbRequest -Times 0 -ParameterFilter { $Type -eq 'ManagedDevices' }
        Should -Invoke New-CIPPDbRequest -Times 0 -ParameterFilter { $Type -eq 'Users' }
    }

    It 'refuses <Case>' -ForEach @(
        @{ Case = 'a user property in the devices rules'; Rule = { Rule @(Cond 'department' 'eq' 'IT') }; Type = 'devices'; Message = "*does not apply to devices*" }
        @{ Case = 'a device property in the users rules'; Rule = { Rule @(Cond 'devices.isCompliant' 'eq' $true) }; Type = 'users'; Message = "*does not apply to users*" }
        @{ Case = 'an owner condition in the devices rules'; Rule = { Rule @(Cond 'groupMember' 'ownerOf' @('g1')) }; Type = 'devices'; Message = '*Only users own groups*' }
        @{ Case = 'an unknown object type'; Rule = { Rule @(Cond 'department' 'eq' 'IT') }; Type = 'printers'; Message = '*users, devices or groups*' }
    ) {
        { Invoke-CIPPAudienceEvaluation -Rule (& $Rule) -ObjectType $Type -ValidateOnly } | Should -Throw -ExceptionType ([System.ArgumentException]) -ExpectedMessage $Message
    }

    It 'reads an audience in another section as its members of the same type, and none when it has no such rules' {
        $Audiences = @{
            people = [PSCustomObject]@{ GUID = 'people'; rules = [PSCustomObject]@{ users = (Rule @(Cond 'department' 'exists' $null)) } }
            laptops = [PSCustomObject]@{ GUID = 'laptops'; rules = [PSCustomObject]@{ users = (Rule @(Cond 'department' 'exists' $null)); devices = (Rule @(Cond 'devices.operatingSystem' 'eq' 'Windows')) } }
        }
        @((Invoke-CIPPAudienceEvaluation -TenantFilter 'contoso.com' -Rule (Rule @(Cond 'groupMember' 'in' @('audience:people'))) -Audiences $Audiences -ObjectType 'devices').MemberIds) | Should -BeNullOrEmpty
        @((Invoke-CIPPAudienceEvaluation -TenantFilter 'contoso.com' -Rule (Rule @(Cond 'groupMember' 'in' @('audience:laptops'))) -Audiences $Audiences -ObjectType 'devices').MemberIds | Sort-Object) | Should -Be @('device1', 'device3')
    }

    It 'nests, writes a negation with opposite operators, and leaves out another audience across caches' {
        $Admins = Rule @(Cond 'adminRole' 'notEmpty' $null)
        $Rule = Rule @((Cond 'license' 'notEmpty' $null), (Rule @((Cond 'mfaRegistered' 'eq' $true), (Cond 'riskLevel' 'eq' 'low')) 'any'))
        Get-MemberId $Rule | Should -Be @('u1', 'u2')
        # Not (registered or low risk), written as: not registered and not low risk.
        $Rule = Rule @((Cond 'license' 'notEmpty' $null), (Rule @((Cond 'mfaRegistered' 'eq' $false), (Cond 'riskLevel' 'ne' 'low'))))
        Get-MemberId $Rule | Should -Be @('u4')
        @((Invoke-CIPPAudienceEvaluation -TenantFilter 'contoso.com' -Rule (Rule @(Cond 'userType' 'exists' $null)) -Audiences @{ admins = $Admins }).MemberIds | Sort-Object) | Should -Be @('u1', 'u2', 'u4')
        @((Invoke-CIPPAudienceEvaluation -TenantFilter 'contoso.com' -Rule (Rule @((Cond 'userType' 'exists' $null), (Cond 'groupMember' 'notIn' @('audience:admins')))) -Audiences @{ admins = $Admins }).MemberIds) | Should -BeNullOrEmpty
    }

    It 'follows the <Source> cache: <Change>' -ForEach @(
        @{ Source = 'Users'; Change = 'a licence assigned'; Rule = @{ p = 'license'; o = 'containsAny'; v = @('s1') }; Before = @('u1', 'u2'); After = @('u1', 'u2', 'u3'); Mutate = { $script:Fixture.Users[2].assignedLicenses = @(@{ skuId = 's1' }) } }
        @{ Source = 'MFAState'; Change = 'a user registering'; Rule = @{ p = 'mfaRegistered'; o = 'eq'; v = $false }; Before = @('u2', 'u3', 'u4'); After = @('u3', 'u4'); Mutate = { $script:Fixture.MFAState[1].MFARegistration = $true } }
        @{ Source = 'UserRegistrationDetails'; Change = 'a method removed'; Rule = @{ p = 'mfaMethods'; o = 'containsAny'; v = @('fido2SecurityKey') }; Before = @('u2'); After = @(); Mutate = { $script:Fixture.UserRegistrationDetails[1].methodsRegistered = @('mobilePhone') } }
        @{ Source = 'RiskyUsers'; Change = 'a new risky user'; Rule = @{ p = 'riskLevel'; o = 'eq'; v = 'high' }; Before = @('u1'); After = @('u1', 'u3'); Mutate = { $script:Fixture.RiskyUsers += [PSCustomObject]@{ id = 'u3'; riskLevel = 'high' } } }
        @{ Source = 'Mailboxes'; Change = 'a mailbox converted'; Rule = @{ p = 'mailboxType'; o = 'eq'; v = 'SharedMailbox' }; Before = @('u2'); After = @('u1', 'u2'); Mutate = { $script:Fixture.Mailboxes[0].recipientTypeDetails = 'SharedMailbox' } }
        @{ Source = 'Roles'; Change = 'a role-assignable group member added'; Rule = @{ p = 'adminRole'; o = 'containsAny'; v = @('62e90394-69f5-4237-9190-012177145e10') }; Before = @('u1', 'u4'); After = @('u1', 'u3', 'u4'); Mutate = { $script:Fixture.Groups[2].members = @(@{ id = 'u4' }, @{ id = 'u3' }) } }
        @{ Source = 'RoleEligibilitySchedules'; Change = 'an eligibility removed'; Rule = @{ p = 'eligibleAdminRole'; o = 'notEmpty' }; Before = @('u2', 'u4'); After = @('u4'); Mutate = { $script:Fixture.RoleEligibilitySchedules = @($script:Fixture.RoleEligibilitySchedules[1]) } }
        @{ Source = 'ManagedDevices'; Change = 'a device becoming compliant'; Rule = @{ p = 'deviceCompliance'; o = 'containsAny'; v = @('noncompliant') }; Before = @('u1'); After = @(); Mutate = { $script:Fixture.ManagedDevices[1].complianceState = 'compliant' } }
        @{ Source = 'Groups'; Change = 'a nested member removed'; Rule = @{ p = 'groupMember'; o = 'in'; v = @('g1') }; Before = @('u1', 'u2'); After = @('u1'); Mutate = { $script:Fixture.Groups[1].members = @() } }
    ) {
        $R = Rule @(Cond $Rule.p $Rule.o $Rule.v)
        Get-MemberId $R | Should -Be $Before
        & $Mutate
        Get-MemberId $R | Should -Be $After
    }

    It 'refuses a <Source> cache that was never collected' -ForEach @(
        @{ Source = 'Users'; Rule = @{ p = 'department'; o = 'exists' } }
        @{ Source = 'MFAState'; Rule = @{ p = 'mfaCapable'; o = 'eq'; v = $true } }
        @{ Source = 'UserRegistrationDetails'; Rule = @{ p = 'mfaMethods'; o = 'notEmpty' } }
        @{ Source = 'RiskyUsers'; Rule = @{ p = 'riskLevel'; o = 'exists' } }
        @{ Source = 'Mailboxes'; Rule = @{ p = 'mailboxType'; o = 'exists' } }
        @{ Source = 'Roles'; Rule = @{ p = 'adminRole'; o = 'notEmpty' } }
        @{ Source = 'RoleEligibilitySchedules'; Rule = @{ p = 'eligibleAdminRole'; o = 'notEmpty' } }
        @{ Source = 'ManagedDevices'; Rule = @{ p = 'deviceCompliance'; o = 'notEmpty' } }
        @{ Source = 'Groups'; Rule = @{ p = 'groupMember'; o = 'in'; v = @('g1') } }
    ) {
        $script:Counts[$Source] = $null
        { Get-MemberId (Rule @(Cond $Rule.p $Rule.o $Rule.v)) } | Should -Throw -ExceptionType ([System.Management.Automation.ItemNotFoundException]) -ExpectedMessage "*$Source cache has not been collected*"
    }

    It 'reads a <_> cache however old it is: the baseline engine keeps it fresh' -ForEach @('Users', 'MFAState', 'UserRegistrationDetails', 'RiskyUsers', 'Mailboxes', 'Roles', 'RoleEligibilitySchedules', 'ManagedDevices', 'Groups') {
        $Rules = @{
            Users = @{ p = 'department'; o = 'exists' }; MFAState = @{ p = 'mfaCapable'; o = 'eq'; v = $true }; UserRegistrationDetails = @{ p = 'mfaMethods'; o = 'notEmpty' }
            RiskyUsers = @{ p = 'riskLevel'; o = 'exists' }; Mailboxes = @{ p = 'mailboxType'; o = 'exists' }; Roles = @{ p = 'adminRole'; o = 'notEmpty' }
            RoleEligibilitySchedules = @{ p = 'eligibleAdminRole'; o = 'notEmpty' }; ManagedDevices = @{ p = 'deviceCompliance'; o = 'notEmpty' }; Groups = @{ p = 'groupMember'; o = 'in'; v = @('g1') }
        }
        $script:Counts[$_] = [PSCustomObject]@{ DataCount = 3; Timestamp = [datetimeoffset]::UtcNow.AddHours(-49) }
        { Get-MemberId (Rule @(Cond $Rules[$_].p $Rules[$_].o $Rules[$_].v)) } | Should -Not -Throw
    }

    It 'reads a collected but empty <Source> cache as nobody having data' -ForEach @(
        @{ Source = 'UserRegistrationDetails'; Rule = @{ p = 'mfaMethods'; o = 'isEmpty' }; E = @('u1', 'u2', 'u3', 'u4') }
        @{ Source = 'RiskyUsers'; Rule = @{ p = 'riskLevel'; o = 'eq'; v = 'none' }; E = @('u1', 'u2', 'u3', 'u4') }
        @{ Source = 'Mailboxes'; Rule = @{ p = 'mailboxType'; o = 'exists' }; E = @() }
        @{ Source = 'Roles'; Rule = @{ p = 'adminRole'; o = 'notEmpty' }; E = @() }
        @{ Source = 'RoleEligibilitySchedules'; Rule = @{ p = 'eligibleAdminRole'; o = 'isEmpty' }; E = @('u1', 'u2', 'u3', 'u4') }
        @{ Source = 'ManagedDevices'; Rule = @{ p = 'deviceOperatingSystem'; o = 'notEmpty' }; E = @() }
    ) {
        $script:Counts[$Source] = [PSCustomObject]@{ DataCount = 0; Timestamp = [datetimeoffset]::UtcNow }
        Get-MemberId (Rule @(Cond $Rule.p $Rule.o $Rule.v)) | Should -Be $E
        Should -Invoke New-CIPPDbRequest -Times 0 -Exactly -ParameterFilter { $Type -eq $Source }
    }

    It 'refuses <P> without data for anyone, instead of reading everyone as missing' -ForEach @(
        @{ P = 'mfaRegistered'; Source = 'MFAState'; Clear = { foreach ($R in $script:Fixture.MFAState) { $R.MFARegistration = $null } } }
        @{ P = 'mfaCapable'; Source = 'MFAState'; Clear = { foreach ($R in $script:Fixture.MFAState) { $R.MFACapable = $null } } }
        @{ P = 'lastSignIn'; Source = 'Users'; Clear = { foreach ($R in $script:Fixture.Users) { $R.PSObject.Properties.Remove('signInActivity') } } }
        @{ P = 'lastSuccessfulSignIn'; Source = 'Users'; Clear = { foreach ($R in $script:Fixture.Users) { $R.PSObject.Properties.Remove('signInActivity') } } }
    ) {
        & $Clear
        $Operator = if ($P -like 'last*') { 'olderThan' } else { 'eq' }
        $Value = if ($P -like 'last*') { 'P1D' } else { $false }
        { Get-MemberId (Rule @(Cond $P $Operator $Value)) } | Should -Throw -ExceptionType ([System.Management.Automation.ItemNotFoundException]) -ExpectedMessage "*$Source cache*holds no '$P' data*"
    }

    It 'refuses <P> on a tenant without <Licence>, and reports a failed licence lookup as a failure' -ForEach @(
        @{ P = 'lastSignIn'; O = 'exists'; Licence = 'Entra' }
        @{ P = 'mfaRegistered'; O = 'eq'; V = $true; Licence = 'Entra' }
        @{ P = 'mfaMethods'; O = 'notEmpty'; Licence = 'Entra' }
        @{ P = 'riskLevel'; O = 'exists'; Licence = 'EntraP2' }
        @{ P = 'eligibleAdminRole'; O = 'notEmpty'; Licence = 'PIM' }
        @{ P = 'deviceCompliance'; O = 'notEmpty'; Licence = 'Intune' }
        @{ P = 'mailboxType'; O = 'exists'; Licence = 'Exchange' }
    ) {
        $script:Licensed = @('Entra', 'EntraP2', 'PIM', 'Intune', 'Exchange').Where({ $_ -ne $Licence })
        { Get-MemberId (Rule @(Cond $P $O $V)) } | Should -Throw -ExceptionType ([System.ArgumentException]) -ExpectedMessage "*'$P' needs*"
        Mock Get-CIPPTenantCapabilities { throw 'AADSTS53003 blocked' }
        $Thrown = try { Get-MemberId (Rule @(Cond $P $O $V)) } catch { $_.Exception }
        $Thrown | Should -Not -BeOfType ([System.ArgumentException])
        $Thrown.Message | Should -BeLike '*Could not check the licences*'
    }

    It 'never checks a licence for unlicensed properties' {
        $script:Licensed = @()
        Mock Get-CIPPTenantCapabilities { throw 'should not be called' }
        Get-MemberId (Rule @((Cond 'department' 'exists' $null), (Cond 'adminRole' 'notEmpty' $null), (Cond 'groupMember' 'in' @('g1')))) | Should -Be @('u1', 'u2')
        Should -Invoke Test-CIPPStandardLicense -Times 0 -Exactly
    }

    It 'refuses an empty Users cache, a missing group and a dynamic group' {
        $script:Fixture.Users = @()
        $script:Counts['Users'] = [PSCustomObject]@{ DataCount = 0; Timestamp = [datetimeoffset]::UtcNow }
        { Get-MemberId (Rule @(Cond 'department' 'exists' $null)) } | Should -Throw -ExceptionType ([System.Management.Automation.ItemNotFoundException]) -ExpectedMessage '*no users collected*'
        $script:Fixture = New-Fixture
        $script:Counts = @{}
        { Get-MemberId (Rule @(Cond 'groupMember' 'in' @('nope'))) } | Should -Throw -ExceptionType ([System.Management.Automation.ItemNotFoundException])
        { Get-MemberId (Rule @(Cond 'groupMember' 'in' @('g-dynamic'))) } | Should -Throw -ExceptionType ([System.ArgumentException])
    }

    It 'always includes users named by UPN, or by a display name exactly one member user has' {
        $script:Fixture.Users[1].userType = 'Guest'
        # u1 by UPN, u4 by its own name; u2's name belongs to a guest, and the rest match nobody.
        $Result = Invoke-CIPPAudienceEvaluation -TenantFilter 'contoso.com' -Rule $null -AlwaysInclude 'userPrincipalName-a', 'displayName-b', 'displayName-a-extra', 'nobody', '%unresolved%' -Breakdown
        @($Result.MemberIds | Sort-Object) | Should -Be @('u1', 'u4')
        @($Result.Objects.Where({ $_.pinned })).Count | Should -Be 2
        $script:Fixture.Users[3].displayName = 'displayName-a'
        @((Invoke-CIPPAudienceEvaluation -TenantFilter 'contoso.com' -Rule (Rule @(Cond 'accountEnabled' 'eq' 'false')) -AlwaysInclude 'displayName-a').MemberIds) | Should -Be @('u2')
        { Invoke-CIPPAudienceEvaluation -Rule $null -ValidateOnly } | Should -Throw -ExceptionType ([System.ArgumentException])
        { Invoke-CIPPAudienceEvaluation -Rule $null -AlwaysInclude 'x' -ObjectType 'devices' -ValidateOnly } | Should -Throw -ExceptionType ([System.ArgumentException])
    }

    It 'reads each cache type once, with only the fields the rule uses' {
        $null = Get-MemberId (Rule @((Cond 'license' 'notEmpty' $null), (Cond 'riskLevel' 'eq' 'none'), (Cond 'adminRole' 'isEmpty' $null)))
        Should -Invoke New-CIPPDbRequest -Times 1 -Exactly -ParameterFilter { $Type -eq 'Users' -and $Fields -contains 'assignedLicenses.skuId' -and $Fields -notcontains 'department' }
        Should -Invoke New-CIPPDbRequest -Times 1 -Exactly -ParameterFilter { $Type -eq 'RiskyUsers' -and $Fields -contains 'riskLevel' -and $Fields -notcontains 'riskState' }
        Should -Invoke New-CIPPDbRequest -Times 1 -Exactly -ParameterFilter { $Type -eq 'Roles' -and $Fields -contains 'members.id' }
        Should -Invoke New-CIPPDbRequest -Times 1 -Exactly -ParameterFilter { $Type -eq 'Groups' }
        Should -Invoke New-CIPPDbRequest -Times 0 -Exactly -ParameterFilter { $Type -in 'MFAState', 'Mailboxes', 'ManagedDevices', 'UserRegistrationDetails', 'RoleEligibilitySchedules' }
    }
}
