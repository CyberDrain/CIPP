function Get-CIPPAudiencePropertyCatalog {
    <#
    .SYNOPSIS
        The properties audience rules can use, the cache each one reads, and the operators each kind allows.
    .DESCRIPTION
        Returns @{ ObjectTypes; Sources; Catalog; Operators; LicenceNames }. ObjectTypes: what an audience can hold
        (users, devices or groups): the cache its objects come from, the fields always read, and the field shown as
        each object's name and detail. Sources: per source, the cache Type it reads (when the name differs), the field a
        row joins on (Key), the primary object's field it joins to (PrimaryKey, default id) and whether an object has
        several rows (Many, with Key an array path for Roles). Every property applies to the ObjectTypes it lists
        (users when it lists none). Catalog: per property, its
        Source, the field Path (dotted paths read inside a value), its Kind (string, bool, date, array, group), and
        optionally Missing (the value for a user without a row), Licence (a Test-CIPPStandardLicense preset) and
        RequireData (no value for anyone means the data was never collected), ActivePlans (read only the working
        service plan ids from assignedPlans), plus a Label, a Category and, for the rule
        builder's value input, either Values (a fixed set, value to label), a Picker (licenses, servicePlans, roles, groups,
        countries or languages) or Suggest (offer the values the tenant's cache already holds). Used by Invoke-CIPPAudienceEvaluation
        and by the rule builder.
    .FUNCTIONALITY
        Internal
    #>
    [CmdletBinding()]
    param()
    $ObjectTypes = [ordered]@{
        users   = @{ Source = 'Users'; Fields = @('id', 'userPrincipalName', 'displayName', 'mail'); Name = 'userPrincipalName'; Detail = 'userPrincipalName'; Label = 'Users' }
        devices = @{ Source = 'Devices'; Fields = @('id', 'displayName', 'operatingSystem'); Name = 'displayName'; Detail = 'operatingSystem'; Label = 'Devices' }
        # Only plain security groups can be members of another security group: Microsoft 365, distribution and
        # mail-enabled groups are left out of a groups section.
        groups  = @{ Source = 'Groups'; Fields = @('id', 'displayName', 'mail', 'securityEnabled', 'mailEnabled', 'groupTypes'); Name = 'displayName'; Detail = 'mail'; Label = 'Groups' }
    }
    # Row sources join to the audience's objects on Key; Many sources collect one value per matching row (Key may be an
    # array path).
    $Sources = @{
        Devices                  = @{ Key = 'id' }
        # A device re-enrolled in Intune can have several records: the most recently synced one is read.
        DeviceManagedDevices     = @{ Type = 'ManagedDevices'; Key = 'azureADDeviceId'; PrimaryKey = 'deviceId'; Newest = 'lastSyncDateTime' }
        Users                    = @{ Key = 'id' }
        MFAState                 = @{ Key = 'ID' }
        UserRegistrationDetails  = @{ Key = 'id' }
        RiskyUsers               = @{ Key = 'id' }
        Mailboxes                = @{ Key = 'ExternalDirectoryObjectId' }
        Roles                    = @{ Key = 'members.id'; Many = $true; ExpandGroups = $true }
        RoleEligibilitySchedules = @{ Key = 'principalId'; Many = $true; ExpandGroups = $true }
        ManagedDevices           = @{ Key = 'userId'; Many = $true }
        Groups                   = @{ Key = 'id' }
    }
    $Catalog = @{}
    foreach ($Name in 'displayName', 'userPrincipalName', 'givenName', 'surname', 'mail', 'mailNickname', 'jobTitle', 'department', 'companyName', 'officeLocation', 'streetAddress', 'city', 'state', 'country', 'postalCode', 'mobilePhone', 'usageLocation', 'preferredLanguage', 'preferredDataLocation', 'userType', 'externalUserState', 'passwordPolicies', 'employeeId', 'employeeType', 'onPremisesSamAccountName', 'onPremisesDomainName', 'onPremisesDistinguishedName') {
        $Catalog[$Name] = @{ Source = 'Users'; Path = $Name; Kind = 'string' }
    }
    foreach ($Name in 'division', 'costCenter') { $Catalog[$Name] = @{ Source = 'Users'; Path = "employeeOrgData.$Name"; Kind = 'string' } }
    foreach ($i in 1..15) { $Catalog["extensionAttribute$i"] = @{ Source = 'Users'; Path = "onPremisesExtensionAttributes.extensionAttribute$i"; Kind = 'string' } }
    foreach ($Name in 'accountEnabled', 'onPremisesSyncEnabled') { $Catalog[$Name] = @{ Source = 'Users'; Path = $Name; Kind = 'bool' } }
    # Graph leaves this blank for users never synced from on-premises.
    $Catalog['onPremisesSyncEnabled'].Missing = $false
    foreach ($Name in 'createdDateTime', 'lastPasswordChangeDateTime', 'employeeHireDate', 'onPremisesLastSyncDateTime') { $Catalog[$Name] = @{ Source = 'Users'; Path = $Name; Kind = 'date' } }
    $Catalog['lastSignIn'] = @{ Source = 'Users'; Path = 'signInActivity.lastSignInDateTime'; Kind = 'date'; Licence = 'Entra'; RequireData = $true }
    $Catalog['lastSuccessfulSignIn'] = @{ Source = 'Users'; Path = 'signInActivity.lastSuccessfulSignInDateTime'; Kind = 'date'; Licence = 'Entra'; RequireData = $true }
    $Catalog['manager'] = @{ Source = 'Users'; Path = 'manager.userPrincipalName'; Kind = 'string' }
    $Catalog['license'] = @{ Source = 'Users'; Path = 'assignedLicenses.skuId'; Kind = 'array' }
    $Catalog['servicePlan'] = @{ Source = 'Users'; Path = 'assignedPlans'; Kind = 'array'; ActivePlans = $true }
    $Catalog['proxyAddresses'] = @{ Source = 'Users'; Path = 'proxyAddresses'; Kind = 'array' }
    $Catalog['mfaRegistered'] = @{ Source = 'MFAState'; Path = 'MFARegistration'; Kind = 'bool'; Missing = $false; Licence = 'Entra'; RequireData = $true }
    $Catalog['mfaCapable'] = @{ Source = 'MFAState'; Path = 'MFACapable'; Kind = 'bool'; Missing = $false; Licence = 'Entra'; RequireData = $true }
    $Catalog['perUserMfa'] = @{ Source = 'Users'; Path = 'perUserMfaState'; Kind = 'string' }
    $Catalog['mfaMethods'] = @{ Source = 'UserRegistrationDetails'; Path = 'methodsRegistered'; Kind = 'array'; Licence = 'Entra' }
    $Catalog['riskLevel'] = @{ Source = 'RiskyUsers'; Path = 'riskLevel'; Kind = 'string'; Missing = 'none'; Licence = 'EntraP2' }
    $Catalog['riskState'] = @{ Source = 'RiskyUsers'; Path = 'riskState'; Kind = 'string'; Missing = 'none'; Licence = 'EntraP2' }
    $Catalog['mailboxType'] = @{ Source = 'Mailboxes'; Path = 'recipientTypeDetails'; Kind = 'string'; Licence = 'Exchange' }
    foreach ($Name in 'HiddenFromAddressListsEnabled', 'LitigationHoldEnabled', 'ArchiveEnabled', 'AuditEnabled') { $Catalog["mailbox$Name"] = @{ Source = 'Mailboxes'; Path = $Name; Kind = 'bool'; Licence = 'Exchange' } }
    foreach ($Name in 'ForwardingSmtpAddress', 'InternalForwardingAddress', 'RetentionPolicy') { $Catalog["mailbox$Name"] = @{ Source = 'Mailboxes'; Path = $Name; Kind = 'string'; Licence = 'Exchange' } }
    $Catalog['adminRole'] = @{ Source = 'Roles'; Path = 'roleTemplateId'; Kind = 'array' }
    $Catalog['eligibleAdminRole'] = @{ Source = 'RoleEligibilitySchedules'; Path = 'roleDefinitionId'; Kind = 'array'; Licence = 'PIM' }
    $Catalog['deviceOperatingSystem'] = @{ Source = 'ManagedDevices'; Path = 'operatingSystem'; Kind = 'array'; Licence = 'Intune' }
    $Catalog['deviceCompliance'] = @{ Source = 'ManagedDevices'; Path = 'complianceState'; Kind = 'array'; Licence = 'Intune' }
    $LicenceNames = @{ Entra = 'Entra ID P1 or P2'; EntraP2 = 'Entra ID P2'; PIM = 'Entra ID P2 or ID Governance'; Intune = 'Intune'; Exchange = 'Exchange Online' }
    # Path is only read to suggest the tenant's group names; membership itself follows members.id.
    $Catalog['groupMember'] = @{ Source = 'Groups'; Path = 'displayName'; Kind = 'group'; ObjectTypes = @('users', 'devices', 'groups') }

    # Devices: Entra device objects, with Intune's record of the same device where there is one.
    foreach ($Name in 'displayName', 'operatingSystem', 'operatingSystemVersion', 'trustType', 'enrollmentProfileName', 'managementType') { $Catalog["devices.$Name"] = @{ Source = 'Devices'; Path = $Name; Kind = 'string'; ObjectTypes = @('devices') } }
    foreach ($Name in 'accountEnabled', 'isManaged', 'isCompliant', 'onPremisesSyncEnabled') { $Catalog["devices.$Name"] = @{ Source = 'Devices'; Path = $Name; Kind = 'bool'; ObjectTypes = @('devices') } }
    # Blank for devices without management or never synced: read as false.
    foreach ($Name in 'isManaged', 'isCompliant', 'onPremisesSyncEnabled') { $Catalog["devices.$Name"].Missing = $false }
    $Catalog['devices.lastSignIn'] = @{ Source = 'Devices'; Path = 'approximateLastSignInDateTime'; Kind = 'date'; ObjectTypes = @('devices') }
    # The Autopilot group tag is the physical id that starts with [OrderId]:
    $Catalog['devices.groupTag'] = @{ Source = 'Devices'; Path = 'physicalIds'; ItemPrefix = '[OrderId]:'; Kind = 'string'; ObjectTypes = @('devices') }
    foreach ($Name in 'ownerType', 'manufacturer', 'model', 'userPrincipalName', 'complianceState', 'deviceEnrollmentType') { $Catalog["devices.$Name"] = @{ Source = 'DeviceManagedDevices'; Path = $Name; Kind = 'string'; Licence = 'Intune'; ObjectTypes = @('devices') } }
    $Catalog['devices.lastSyncDateTime'] = @{ Source = 'DeviceManagedDevices'; Path = 'lastSyncDateTime'; Kind = 'date'; Licence = 'Intune'; ObjectTypes = @('devices') }

    # Groups: a group audience's members are groups, which nest in its own group.
    foreach ($Name in 'displayName', 'mail', 'visibility') { $Catalog["groups.$Name"] = @{ Source = 'Groups'; Path = $Name; Kind = 'string'; ObjectTypes = @('groups') } }
    foreach ($Name in 'isAssignableToRole', 'onPremisesSyncEnabled') { $Catalog["groups.$Name"] = @{ Source = 'Groups'; Path = $Name; Kind = 'bool'; ObjectTypes = @('groups'); Missing = $false } }
    $Catalog['groups.groupTypes'] = @{ Source = 'Groups'; Path = 'groupTypes'; Kind = 'array'; ObjectTypes = @('groups') }
    $Catalog['groups.createdDateTime'] = @{ Source = 'Groups'; Path = 'createdDateTime'; Kind = 'date'; ObjectTypes = @('groups') }
    $Operators = @{
        string = @('eq', 'ne', 'in', 'notIn', 'startsWith', 'notStartsWith', 'contains', 'notContains', 'exists', 'notExists')
        bool   = @('eq')
        date   = @('olderThan', 'newerThan', 'exists', 'notExists')
        array  = @('containsAny', 'containsNone', 'containsAll', 'isEmpty', 'notEmpty')
        group  = @('in', 'notIn', 'inAll', 'directIn', 'ownerOf', 'notOwnerOf')
    }

    # What a technician sees in the rule builder, and which picker offers a property's values.
    $Labels = @{
        'devices.displayName' = 'Name'; 'devices.operatingSystem' = 'Operating system'; 'devices.operatingSystemVersion' = 'OS version'
        'devices.trustType' = 'Join type'; 'devices.enrollmentProfileName' = 'Enrollment profile'; 'devices.managementType' = 'Management type'
        'devices.accountEnabled' = 'Enabled'; 'devices.isManaged' = 'Managed'; 'devices.isCompliant' = 'Compliant'
        'devices.onPremisesSyncEnabled' = 'Synced from on-premises'; 'devices.lastSignIn' = 'Last sign-in'; 'devices.groupTag' = 'Autopilot group tag'
        'devices.ownerType' = 'Ownership'; 'devices.manufacturer' = 'Manufacturer'; 'devices.model' = 'Model'; 'devices.userPrincipalName' = 'Primary user'
        'devices.complianceState' = 'Intune compliance'; 'devices.deviceEnrollmentType' = 'Enrollment type'; 'devices.lastSyncDateTime' = 'Last Intune sync'
        'groups.displayName' = 'Name'; 'groups.mail' = 'Email address'; 'groups.visibility' = 'Visibility'
        'groups.isAssignableToRole' = 'Role-assignable'; 'groups.onPremisesSyncEnabled' = 'Synced from on-premises'
        'groups.groupTypes' = 'Group types'; 'groups.createdDateTime' = 'Created'
        displayName = 'Display name'; userPrincipalName = 'User principal name'; givenName = 'First name'; surname = 'Last name'
        mail = 'Email address'; mailNickname = 'Alias'; jobTitle = 'Job title'; department = 'Department'; companyName = 'Company'
        officeLocation = 'Office'; streetAddress = 'Street address'; city = 'City'; state = 'State or province'; country = 'Country or region'
        postalCode = 'Postal code'; mobilePhone = 'Mobile phone'; usageLocation = 'Usage location'; preferredLanguage = 'Preferred language'
        preferredDataLocation = 'Preferred data location'; userType = 'User type'; externalUserState = 'Guest invitation state'
        passwordPolicies = 'Password policies'; employeeId = 'Employee ID'; employeeType = 'Employee type'; division = 'Division'
        costCenter = 'Cost center'; employeeHireDate = 'Hire date'; onPremisesSamAccountName = 'On-premises account name (sAMAccountName)'
        onPremisesDomainName = 'On-premises domain'; onPremisesDistinguishedName = 'On-premises distinguished name (OU path)'
        onPremisesLastSyncDateTime = 'Last synced from on-premises'; accountEnabled = 'Account enabled'
        onPremisesSyncEnabled = 'Synced from on-premises'; createdDateTime = 'Created'; lastPasswordChangeDateTime = 'Password last changed'
        lastSignIn = 'Last sign-in'; lastSuccessfulSignIn = 'Last successful sign-in'; manager = 'Manager (user principal name)'; license = 'Licenses'; servicePlan = 'Service plans'
        mailboxHiddenFromAddressListsEnabled = 'Mailbox hidden from address lists'; mailboxLitigationHoldEnabled = 'Litigation hold'
        mailboxArchiveEnabled = 'Archive enabled'; mailboxAuditEnabled = 'Mailbox auditing'; mailboxForwardingSmtpAddress = 'Forwards to an email address (SMTP forwarding)'
        mailboxInternalForwardingAddress = 'Forwards to an internal recipient'; mailboxRetentionPolicy = 'Retention policy'
        proxyAddresses = 'Email addresses (proxy addresses)'; mfaRegistered = 'Registered for MFA'; mfaCapable = 'MFA capable'
        perUserMfa = 'Per-user MFA state'; mfaMethods = 'Registered MFA methods'; riskLevel = 'Risk level'; riskState = 'Risk state'
        mailboxType = 'Mailbox type'; adminRole = 'Active admin roles'; eligibleAdminRole = 'Eligible admin roles (PIM)'
        deviceOperatingSystem = 'Device operating systems'; deviceCompliance = 'Device compliance states'; groupMember = 'Member of group or audience'
    }
    foreach ($i in 1..15) { $Labels["extensionAttribute$i"] = "Extension attribute $i (custom attribute $i)" }
    $Categories = @{ Users = 'User'; Devices = 'Device'; DeviceManagedDevices = 'Intune'; MFAState = 'Authentication'; UserRegistrationDetails = 'Authentication'; RiskyUsers = 'Risk'; Mailboxes = 'Mailbox'; Roles = 'Admin roles'; RoleEligibilitySchedules = 'Admin roles'; ManagedDevices = 'Devices'; Groups = 'Groups' }
    $PropertyCategories = @{}
    foreach ($Name in 'jobTitle', 'department', 'companyName', 'officeLocation', 'employeeId', 'employeeType', 'division', 'costCenter', 'employeeHireDate', 'manager') { $PropertyCategories[$Name] = 'Organization' }
    foreach ($Name in 'streetAddress', 'city', 'state', 'country', 'postalCode', 'mobilePhone', 'usageLocation', 'preferredLanguage', 'preferredDataLocation') { $PropertyCategories[$Name] = 'Contact and location' }
    foreach ($Name in 'onPremisesSyncEnabled', 'onPremisesSamAccountName', 'onPremisesDomainName', 'onPremisesDistinguishedName', 'onPremisesLastSyncDateTime') { $PropertyCategories[$Name] = 'On-premises' }
    foreach ($i in 1..15) { $PropertyCategories["extensionAttribute$i"] = 'Extension attributes' }
    $Pickers = @{ license = 'licenses'; servicePlan = 'servicePlans'; adminRole = 'roles'; eligibleAdminRole = 'roles'; groupMember = 'groups'; usageLocation = 'countries'; preferredLanguage = 'languages' }
    # Fixed value sets: the stored value, then what the rule builder shows.
    $Values = @{
        userType          = [ordered]@{ Member = 'Member'; Guest = 'Guest' }
        externalUserState = [ordered]@{ PendingAcceptance = 'Invitation not yet accepted'; Accepted = 'Invitation accepted' }
        perUserMfa        = [ordered]@{ disabled = 'Disabled'; enabled = 'Enabled'; enforced = 'Enforced' }
        riskLevel         = [ordered]@{ none = 'None'; low = 'Low'; medium = 'Medium'; high = 'High'; hidden = 'Hidden' }
        riskState         = [ordered]@{ none = 'None'; atRisk = 'At risk'; confirmedCompromised = 'Confirmed compromised'; remediated = 'Remediated'; dismissed = 'Dismissed'; confirmedSafe = 'Confirmed safe' }
        mailboxType       = [ordered]@{ UserMailbox = 'User mailbox'; SharedMailbox = 'Shared mailbox'; RoomMailbox = 'Room mailbox'; EquipmentMailbox = 'Equipment mailbox'; SchedulingMailbox = 'Scheduling mailbox' }
        mfaMethods        = [ordered]@{
            microsoftAuthenticatorPush = 'Microsoft Authenticator (push)'; microsoftAuthenticatorPasswordless = 'Microsoft Authenticator (passwordless)'
            softwareOneTimePasscode = 'Authenticator app code'; hardwareOneTimePasscode = 'Hardware token'; fido2SecurityKey = 'FIDO2 security key'
            passKeyDeviceBound = 'Passkey'; passKeyDeviceBoundAuthenticator = 'Passkey in Microsoft Authenticator'; passKeyDeviceBoundWindowsHello = 'Passkey in Windows Hello'
            windowsHelloForBusiness = 'Windows Hello for Business'; macOsSecureEnclaveKey = 'macOS platform credential'; temporaryAccessPass = 'Temporary Access Pass'
            mobilePhone = 'Mobile phone (SMS or call)'; alternateMobilePhone = 'Alternate mobile phone'; officePhone = 'Office phone'; email = 'Email'; securityQuestion = 'Security questions'
            appPassword = 'App password'; externalAuthenticationMethod = 'External authentication method'
        }
        deviceCompliance  = [ordered]@{ compliant = 'Compliant'; noncompliant = 'Not compliant'; inGracePeriod = 'In grace period'; conflict = 'Conflict'; error = 'Error'; configManager = 'Managed by Configuration Manager'; unknown = 'Unknown' }
        'devices.trustType' = [ordered]@{ AzureAd = 'Microsoft Entra joined'; ServerAd = 'Microsoft Entra hybrid joined'; Workplace = 'Microsoft Entra registered' }
        'devices.ownerType' = [ordered]@{ company = 'Corporate'; personal = 'Personal'; unknown = 'Unknown' }
        'groups.visibility' = [ordered]@{ Public = 'Public'; Private = 'Private'; HiddenMembership = 'Hidden membership' }
        'groups.groupTypes' = [ordered]@{ DynamicMembership = 'Dynamic membership' }
    }
    $Values['devices.complianceState'] = $Values.deviceCompliance
    # Free text where a tenant's values repeat, so the rule builder can offer the ones its cache holds.
    $Suggest = @('jobTitle', 'department', 'companyName', 'officeLocation', 'city', 'state', 'country', 'postalCode', 'preferredDataLocation', 'passwordPolicies', 'employeeType', 'division', 'costCenter', 'onPremisesDomainName', 'mailboxRetentionPolicy', 'deviceOperatingSystem', 'devices.operatingSystem', 'devices.operatingSystemVersion', 'devices.enrollmentProfileName', 'devices.managementType', 'devices.groupTag', 'devices.manufacturer', 'devices.model', 'devices.deviceEnrollmentType', 'groupMember') + @(foreach ($i in 1..15) { "extensionAttribute$i" })
    foreach ($Name in @($Catalog.Keys)) {
        $Catalog[$Name].Label = $Labels[$Name] ?? $Name
        $Catalog[$Name].Category = $PropertyCategories[$Name] ?? $Categories[$Catalog[$Name].Source]
        if ($Pickers.ContainsKey($Name)) { $Catalog[$Name].Picker = $Pickers[$Name] }
        if ($Values.ContainsKey($Name)) { $Catalog[$Name].Values = $Values[$Name] }
        if ($Name -in $Suggest) { $Catalog[$Name].Suggest = $true }
        if (-not $Catalog[$Name].ObjectTypes) { $Catalog[$Name].ObjectTypes = @('users') }
    }

    @{ ObjectTypes = $ObjectTypes; Sources = $Sources; Catalog = $Catalog; Operators = $Operators; LicenceNames = $LicenceNames }
}
