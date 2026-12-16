function Invoke-ListIntunePolicyFailures {
    <#
    .FUNCTIONALITY
        Entrypoint
    .ROLE
        Endpoint.MEM.Read
    .DESCRIPTION
        Lists the Intune configuration policies (settings catalog, device configuration profiles, administrative templates and endpoint security) that have at least one device in Error or Conflict, from the same report as Intune's Assignment failures view. With policyId it returns that policy's affected devices and its failing settings with error and conflict device counts. With policyId and detail=conflicts it names the other policies in conflict on the same devices, with detail=deletedPolicies the deleted policies that devices without such a policy still report, and with detail=device, deviceId and userId the settings failing on that one device and the other policies in conflict on it.
    #>
    [CmdletBinding()]
    param($Request, $TriggerMetadata)

    $TenantFilter = $Request.Query.tenantFilter
    # Policy id (GUID) to drill into; omit for the list of failing policies
    $PolicyId = $Request.Query.policyId
    # The policy's PolicyBaseTypeName from the list; decides how conflicting policies are looked up
    $PolicyBaseTypeName = $Request.Query.policyBaseTypeName
    # With policyId: omit for devices and failing settings, conflicts for the policies in conflict with it, deletedPolicies for deleted policies its devices still report, device for one device's failing settings and conflicting policies
    $Detail = $Request.Query.detail
    # Comma-separated ids of the conflicting policies already found; used with detail=deletedPolicies
    $PartnerIds = $Request.Query.partnerIds
    # Intune device id (GUID) from the policy's device list; used with detail=device
    $DeviceId = $Request.Query.deviceId
    # User id (GUID) from the same device row; used with detail=device
    $UserId = $Request.Query.userId

    # Report shapes (probed 2026-10-30): the summary and per-policy device reports take a PolicyId filter and
    # no report names the other policies in a conflict. Conflict partners are the device's other policies in
    # conflict on the same setting path (classic profiles), or the settings catalog policies that set a failing
    # setting and are in conflict on the same devices. For one device, getConfigurationSettingsReport (PolicyId,
    # DeviceId and UserId together; probed 2026-12-16) gives each setting's status code and, as ItemId, its
    # settings catalog definition id. getConfigurationSettingNonComplianceReport answers the same filter with no rows.
    $ReportBase = 'https://graph.microsoft.com/beta/deviceManagement/reports'
    $ClassicType = 'Microsoft.Management.Services.Api.DeviceConfiguration'
    $CatalogType = 'DeviceManagementConfigurationPolicy'
    $PolicyTypes = @(
        $ClassicType
        $CatalogType
        'DeviceConfigurationAdmxPolicy'
        'Microsoft.Management.Services.Api.DeviceManagementIntent'
    )
    $URLNames = @{
        $ClassicType                                               = 'deviceConfigurations'
        $CatalogType                                               = 'configurationPolicies'
        'DeviceConfigurationAdmxPolicy'                            = 'groupPolicyConfigurations'
        'Microsoft.Management.Services.Api.DeviceManagementIntent' = 'intents'
    }
    $TypeFilter = ($PolicyTypes | ForEach-Object { "(PolicyBaseTypeName eq '$_')" }) -join ' or '

    if ($Detail -and [string]::IsNullOrWhiteSpace($PolicyId)) {
        return ([HttpResponseContext]@{
                StatusCode = [System.Net.HttpStatusCode]::BadRequest
                Body       = @{ Results = 'policyId is required with detail.' }
            })
    }

    # Single-tenant page: the first render arrives before a tenant is picked, answer it with nothing to show
    if ([string]::IsNullOrWhiteSpace($TenantFilter) -or $TenantFilter -eq 'AllTenants') {
        return ([HttpResponseContext]@{
                StatusCode = [System.Net.HttpStatusCode]::OK
                Body       = @{ Results = @() }
            })
    }

    if ([string]::IsNullOrWhiteSpace($PolicyId)) {
        try {
            $Rows = Get-CIPPIntuneReportRows -TenantFilter $TenantFilter -Uri "$ReportBase/getConfigurationPolicyNonComplianceSummaryReport" -Filter "($TypeFilter)"
        } catch {
            return ([HttpResponseContext]@{
                    StatusCode = [System.Net.HttpStatusCode]::InternalServerError
                    Body       = @{ Results = "Failed to load the policy failure report: $((Get-CippException -Exception $_).NormalizedError)" }
                })
        }
        $Results = @(foreach ($Row in @($Rows)) {
            if (([int64]$Row.NumberOfErrorDevices + [int64]$Row.NumberOfConflictDevices) -le 0) { continue }
            [PSCustomObject]@{
                id                 = $Row.PolicyId
                displayName        = $Row.PolicyName
                PolicyTypeName     = $Row.UnifiedPolicyType_loc ?? $Row.UnifiedPolicyType
                platform           = $Row.UnifiedPolicyPlatformType_loc ?? $Row.UnifiedPolicyPlatformType
                errorDevices       = [int64]$Row.NumberOfErrorDevices
                conflictDevices    = [int64]$Row.NumberOfConflictDevices
                compliantDevices   = [int64]$Row.NumberOfCompliantDevices
                PolicyBaseTypeName = $Row.PolicyBaseTypeName
                URLName            = $URLNames[[string]$Row.PolicyBaseTypeName]
            }
        })
        return ([HttpResponseContext]@{
                StatusCode = [System.Net.HttpStatusCode]::OK
                Body       = @{ Results = @($Results) }
            })
    }

    # The id goes into an OData filter, so only a bare GUID is accepted
    $ParsedId = [guid]::Empty
    if (-not [guid]::TryParse("$PolicyId", [ref]$ParsedId)) {
        return ([HttpResponseContext]@{
                StatusCode = [System.Net.HttpStatusCode]::BadRequest
                Body       = @{ Results = 'policyId must be an Intune policy id.' }
            })
    }
    $PolicyGuid = $ParsedId.ToString()
    $PartnerGuids = [System.Collections.Generic.List[string]]::new()
    foreach ($Id in @("$PartnerIds" -split ',')) {
        if (-not $Id.Trim()) { continue }
        if (-not [guid]::TryParse($Id.Trim(), [ref]$ParsedId)) {
            return ([HttpResponseContext]@{
                    StatusCode = [System.Net.HttpStatusCode]::BadRequest
                    Body       = @{ Results = 'partnerIds must be a comma-separated list of Intune policy ids.' }
                })
        }
        $PartnerGuids.Add($ParsedId.ToString())
    }
    $DetailModes = @('conflicts', 'deletedPolicies', 'device')
    if ($Detail -and $Detail -notin $DetailModes) {
        return ([HttpResponseContext]@{
                StatusCode = [System.Net.HttpStatusCode]::BadRequest
                Body       = @{ Results = 'detail must be conflicts, deletedPolicies or device.' }
            })
    }
    $DeviceGuid = [guid]::Empty
    $UserGuid = [guid]::Empty
    if ($Detail -eq 'device' -and -not ([guid]::TryParse("$DeviceId", [ref]$DeviceGuid) -and [guid]::TryParse("$UserId", [ref]$UserGuid))) {
        return ([HttpResponseContext]@{
                StatusCode = [System.Net.HttpStatusCode]::BadRequest
                Body       = @{ Results = 'deviceId and userId must be the ids from one of the policy''s device rows.' }
            })
    }
    $DeviceReport = "$ReportBase/getConfigurationPolicyNonComplianceReport"
    # The report helper hands back its rows as one array object: read it in ( ), since @( ) would wrap it again

    # A bulk lookup that lost a reply or a page would read as "nothing there", so every request has to come
    # back whole. -AlsoAccept lets a caller treat a status as an answer (a deleted policy answers 400).
    $ReadBulk = {
        param($Requests, [int[]]$AlsoAccept = @())
        $ById = @{}
        if (@($Requests).Count -eq 0) { return $ById }
        foreach ($Response in @(New-GraphBulkRequest -tenantid $TenantFilter -Requests @($Requests))) {
            if ([int]$Response.status -ge 300 -and [int]$Response.status -notin $AlsoAccept) { throw "Intune refused the lookup of $($Response.id): $($Response.body.error.message)" }
            if ($Response.PagingIncomplete) { throw "Intune returned only part of $($Response.id): $($Response.PagingError)" }
            $ById[[string]$Response.id] = $Response
        }
        foreach ($Request in @($Requests)) {
            if (-not $ById.ContainsKey([string]$Request.id)) { throw "Intune did not answer the lookup of $($Request.id)" }
        }
        $ById
    }

    if ($Detail -notin $DetailModes) {
        $Errors = [ordered]@{}
        $Devices = @()
        try {
            # PolicyStatusEnum comes back as a numeric code; ReportStatus carries the word, as on the device page
            $Devices = @(foreach ($Row in (Get-CIPPIntuneReportRows -TenantFilter $TenantFilter -Uri $DeviceReport -Filter "(PolicyId eq '$PolicyGuid')" -OrderBy @('DeviceName'))) {
                    if ($Row.ReportStatus -in @('Error', 'Conflict')) { $Row }
                })
        } catch {
            $Errors['devices'] = "Failed to load devices for policy $($PolicyGuid): $((Get-CippException -Exception $_).NormalizedError)"
        }

        $Settings = @()
        try {
            $Settings = @(foreach ($Row in (Get-CIPPIntuneReportRows -TenantFilter $TenantFilter -Uri "$ReportBase/getConfigurationPolicySettingsDeviceSummaryReport" -Filter "(PolicyId eq '$PolicyGuid')" -OrderBy @('SettingName'))) {
                    if (([int64]$Row.NumberOfErrorDevices + [int64]$Row.NumberOfConflictDevices) -le 0) { continue }
                    [PSCustomObject]@{
                        settingName     = $Row.SettingName
                        settingId       = $Row.SettingId
                        errorDevices    = [int64]$Row.NumberOfErrorDevices
                        conflictDevices = [int64]$Row.NumberOfConflictDevices
                    }
                })
        } catch {
            $Errors['settings'] = "Failed to load setting status for policy $($PolicyGuid): $((Get-CippException -Exception $_).NormalizedError)"
        }

        return ([HttpResponseContext]@{
                StatusCode = Get-CippBulkStatusCode -Total 2 -Failed $Errors.Count
                Body       = @{
                    Results = [ordered]@{
                        settings = @($Settings)
                        devices  = @($Devices)
                        errors   = $Errors
                    }
                }
            })
    }

    if ($Detail -eq 'device') {
        # One device is cheap to ask about exactly: what fails on it, and what else is in conflict there
        $Errors = [ordered]@{}
        $Settings = $null
        try {
            $StatusNames = @{ 4 = 'Not compliant'; 5 = 'Error'; 6 = 'Conflict' }
            $Settings = @(foreach ($Row in (Get-CIPPIntuneReportRows -TenantFilter $TenantFilter -Uri "$ReportBase/getConfigurationSettingsReport" -Filter "(PolicyId eq '$PolicyGuid') and (DeviceId eq '$DeviceGuid') and (UserId eq '$UserGuid')" -OrderBy @())) {
                    # the report lists every setting of the policy; 1 is not applicable and 2 succeeded
                    if ([int]$Row.SettingStatus -le 3) { continue }
                    [PSCustomObject]@{
                        settingName         = $Row.SettingName
                        status              = $StatusNames[[int]$Row.SettingStatus] ?? "Status $($Row.SettingStatus)"
                        errorCode           = if ([int64]$Row.ErrorCode -ne 0) { $Row.ErrorCode }
                        definitionId        = $Row.ItemId
                        conflictingPolicies = $null
                    }
                })
        } catch {
            $Errors['settings'] = "Failed to load the settings failing on this device: $((Get-CippException -Exception $_).NormalizedError)"
        }

        $Policies = $null
        try {
            # The report repeats a policy per user context (the system context has an all-zero user id); one row
            # per policy, in conflict if any context is, remembering the contexts for the setting lookup
            $ByPolicy = [ordered]@{}
            $ConflictUsers = @{}
            foreach ($Row in (Get-CIPPIntuneReportRows -TenantFilter $TenantFilter -Uri "$ReportBase/getConfigurationPoliciesReportForDevice" -Filter "($TypeFilter) and (IntuneDeviceId eq '$DeviceGuid')" -Select @('PolicyId', 'PolicyName', 'PolicyBaseTypeName', 'UnifiedPolicyType', 'ReportStatus', 'UserId'))) {
                if ($Row.ReportStatus -ne 'Conflict') { continue }
                $Id = [string]$Row.PolicyId
                # a conflict that names no policy would read as no conflict at all
                if (-not $Id) { throw 'Intune did not say which policy is in conflict' }
                if ($Id -eq $PolicyGuid) { continue }
                if (-not $ConflictUsers[$Id]) { $ConflictUsers[$Id] = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::OrdinalIgnoreCase) }
                $RowUser = [guid]::Empty
                # a context that cannot be read as an id would be left out of the setting lookup unnoticed
                if (-not [guid]::TryParse("$($Row.UserId)", [ref]$RowUser)) { throw "Intune did not say which user policy $Id is in conflict for" }
                [void]$ConflictUsers[$Id].Add($RowUser.ToString())
                if ($ByPolicy.Contains($Id)) { continue }
                $ByPolicy[$Id] = [PSCustomObject]@{
                    id                 = $Id
                    name               = $Row.PolicyName
                    # UnifiedPolicyType_loc cannot be selected on this report
                    type               = $Row.UnifiedPolicyType
                    status             = $Row.ReportStatus
                    PolicyBaseTypeName = $Row.PolicyBaseTypeName
                    deleted            = $false
                    setsFailingSetting = $null
                }
            }
            # The report keeps listing a deleted policy under the name it had. Intune answers a lookup of a missing
            # policy with the same 400 as its other failures, so a policy is called deleted only when the policy
            # list lacks it as well. Only settings catalog policies are checked: the other types have not been
            # seen lingering.
            $Listed = @(foreach ($Policy in $ByPolicy.Values) { if ($Policy.PolicyBaseTypeName -eq $CatalogType) { $Policy } })
            if ($Listed.Count -gt 0) {
                $Existing = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::OrdinalIgnoreCase)
                foreach ($Policy in @(New-GraphGetRequest -uri "https://graph.microsoft.com/beta/deviceManagement/configurationPolicies?`$select=id" -tenantid $TenantFilter)) {
                    [void]$Existing.Add([string]$Policy.id)
                }
                $Lookups = & $ReadBulk -AlsoAccept 400, 404 -Requests @(foreach ($Policy in $Listed) {
                        if ($Existing.Contains($Policy.id)) { continue }
                        # a malformed id is refused the same way as a missing policy
                        if (-not [guid]::TryParse($Policy.id, [ref]$ParsedId)) { throw "Intune reported a policy id that cannot be looked up: $($Policy.id)" }
                        [PSCustomObject]@{ id = $Policy.id; method = 'GET'; url = "/deviceManagement/configurationPolicies('$($Policy.id)')?`$select=id" }
                    })
                foreach ($Id in @($Lookups.Keys)) { $ByPolicy[$Id].deleted = [int]$Lookups[$Id].status -ge 300 }
            }
            $Policies = @($ByPolicy.Values)
        } catch {
            $Errors['policies'] = "Failed to load the other policies in conflict on this device: $((Get-CippException -Exception $_).NormalizedError)"
        }

        # Which of those policies set a setting in conflict here: settings catalog against settings catalog only,
        # and shown only when every one of them could be read
        if ($null -ne $Settings -and $null -ne $Policies -and $PolicyBaseTypeName -eq $CatalogType) {
            try {
                $Partners = @(foreach ($Policy in $Policies) { if ($Policy.PolicyBaseTypeName -eq $CatalogType -and -not $Policy.deleted) { $Policy } })
                $Paired = [System.Collections.Generic.List[object]]::new()
                foreach ($Setting in $Settings) {
                    if ($Setting.status -eq 'Conflict' -and -not $Setting.definitionId) { throw "Intune did not identify the setting '$($Setting.settingName)'" }
                }
                if ($Partners.Count -gt 0) {
                    $Lookups = & $ReadBulk -Requests @(foreach ($Id in @($PolicyGuid) + @($Partners.id)) {
                            [PSCustomObject]@{ id = $Id; method = 'GET'; url = "/deviceManagement/configurationPolicies('$Id')?`$expand=settings&`$select=id" }
                        })
                    $Definitions = @{}
                    foreach ($Id in @($Lookups.Keys)) {
                        # a reply without its settings would read as "sets nothing"
                        if ($null -eq $Lookups[$Id].body.settings) { throw "Intune returned policy $Id without its settings" }
                        $Definitions[$Id] = Get-CIPPIntuneSettingDefinitionId -Settings $Lookups[$Id].body.settings
                    }
                    foreach ($Policy in $Partners) {
                        # Intune can report a conflict on one side only, so the other policy's settings on this
                        # device count as well; a setting is shared when both policies configure its definition
                        $Shared = [ordered]@{}
                        foreach ($Setting in $Settings) {
                            if ($Setting.status -eq 'Conflict' -and $Definitions[$Policy.id].Contains([string]$Setting.definitionId)) { $Shared[[string]$Setting.definitionId] = $Setting.settingName }
                        }
                        # read in every context the other policy is in conflict for: it can differ from the opened row's
                        foreach ($PartnerUser in $ConflictUsers[$Policy.id]) {
                            foreach ($Row in (Get-CIPPIntuneReportRows -TenantFilter $TenantFilter -Uri "$ReportBase/getConfigurationSettingsReport" -Filter "(PolicyId eq '$($Policy.id)') and (DeviceId eq '$DeviceGuid') and (UserId eq '$PartnerUser')" -OrderBy @())) {
                                if ([int]$Row.SettingStatus -ne 6) { continue }
                                if (-not $Row.ItemId) { throw "Intune did not identify the setting '$($Row.SettingName)' of policy $($Policy.id)" }
                                if ($Definitions[$PolicyGuid].Contains([string]$Row.ItemId) -and -not $Shared.Contains([string]$Row.ItemId)) { $Shared[[string]$Row.ItemId] = $Row.SettingName }
                            }
                        }
                        foreach ($DefinitionId in @($Shared.Keys)) { $Paired.Add(@{ policy = $Policy; definitionId = $DefinitionId; settingName = $Shared[$DefinitionId] }) }
                    }
                }
                # everything was read: only now do the tables take the result
                $Rows = [System.Collections.Generic.List[object]]::new()
                $ByDefinition = @{}
                foreach ($Setting in $Settings) {
                    $Setting.conflictingPolicies = [System.Collections.Generic.List[object]]::new()
                    $Rows.Add($Setting)
                    if ($Setting.definitionId) { $ByDefinition[[string]$Setting.definitionId] = $Setting }
                }
                foreach ($Policy in $Partners) { $Policy.setsFailingSetting = $false }
                foreach ($Pair in $Paired) {
                    $Setting = $ByDefinition[$Pair.definitionId]
                    if (-not $Setting) {
                        # this policy does not report the setting as failing here, so say whose report it is
                        $Setting = [PSCustomObject]@{
                            settingName         = $Pair.settingName
                            status              = 'Conflict in the other policy only'
                            errorCode           = $null
                            definitionId        = $Pair.definitionId
                            conflictingPolicies = [System.Collections.Generic.List[object]]::new()
                        }
                        $ByDefinition[$Pair.definitionId] = $Setting
                        $Rows.Add($Setting)
                    }
                    $Setting.conflictingPolicies.Add([PSCustomObject]@{ id = $Pair.policy.id; name = $Pair.policy.name })
                    $Pair.policy.setsFailingSetting = $true
                }
                $Settings = @($Rows)
            } catch {
                $Errors['match'] = "Failed to work out which policies set the failing settings: $((Get-CippException -Exception $_).NormalizedError)"
            }
        }

        if ($null -eq $Settings -and $null -eq $Policies) {
            return ([HttpResponseContext]@{
                    StatusCode = [System.Net.HttpStatusCode]::InternalServerError
                    Body       = @{ Results = @($Errors.Values) -join ' ' }
                })
        }
        return ([HttpResponseContext]@{
                StatusCode = Get-CippBulkStatusCode -Total 3 -Failed $Errors.Count
                Body       = @{
                    Results = [ordered]@{
                        settings = $Settings
                        policies = $Policies
                        errors   = $Errors
                    }
                }
            })
    }

    # Conflict lookups answer in full or not at all: a list missing the policy that causes the conflict
    # reads as an answer, so any failed call fails the request
    try {
        # The report repeats a device per user context; conflicts are counted per device
        $ConflictDevices = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::OrdinalIgnoreCase)
        foreach ($Row in (Get-CIPPIntuneReportRows -TenantFilter $TenantFilter -Uri $DeviceReport -Filter "(PolicyId eq '$PolicyGuid')" -OrderBy @('DeviceName'))) {
            if ($Row.ReportStatus -eq 'Conflict' -and $Row.IntuneDeviceId) { [void]$ConflictDevices.Add([string]$Row.IntuneDeviceId) }
        }

        if ($Detail -eq 'conflicts' -and $PolicyBaseTypeName -eq $ClassicType -and $ConflictDevices.Count -gt 0) {
            $Settings = [ordered]@{}
            $AddConflict = {
                param($SettingName, $PolicyNames, [switch]$CountDevice)
                if (-not $Settings.Contains([string]$SettingName)) {
                    $Settings[[string]$SettingName] = [PSCustomObject]@{
                        settingName         = $SettingName
                        settingId           = $null
                        errorDevices        = 0
                        conflictDevices     = 0
                        conflictingPolicies = [System.Collections.Generic.List[string]]::new()
                    }
                }
                # The setting report has no rows for classic profiles, so their per-device states supply the count
                if ($CountDevice -and -not $Settings[[string]$SettingName].settingId) { $Settings[[string]$SettingName].conflictDevices++ }
                foreach ($Name in @($PolicyNames)) {
                    if ($Name -and $Settings[[string]$SettingName].conflictingPolicies -notcontains $Name) {
                        $Settings[[string]$SettingName].conflictingPolicies.Add([string]$Name)
                    }
                }
            }
            # Classic profiles: settingStates.sources only names the policy itself, so pair by the other
            # profiles in conflict on the same device that report a conflict on the same setting path
            $StateRequests = foreach ($DeviceId in $ConflictDevices) {
                [PSCustomObject]@{ id = $DeviceId; method = 'GET'; url = "/deviceManagement/managedDevices/$DeviceId/deviceConfigurationStates" }
            }
            $OtherNames = @{}
            $Requests = [System.Collections.Generic.List[object]]::new()
            foreach ($Response in @((& $ReadBulk -Requests @($StateRequests)).Values)) {
                $PolicyIds = [System.Collections.Generic.List[string]]::new()
                $PolicyIds.Add($PolicyGuid)
                foreach ($State in @($Response.body.value | Where-Object { $_.state -eq 'conflict' -and $_.id -ne $PolicyGuid })) {
                    $OtherNames[[string]$State.id] = $State.displayName
                    $PolicyIds.Add([string]$State.id)
                }
                foreach ($Id in $PolicyIds) {
                    $Requests.Add([PSCustomObject]@{
                            id     = "$($Response.id)/$Id"
                            method = 'GET'
                            url    = "/deviceManagement/managedDevices/$($Response.id)/deviceConfigurationStates/$Id/settingStates"
                        })
                }
            }
            $SettingResponses = @((& $ReadBulk -Requests @($Requests)).Values)
            foreach ($Device in @($SettingResponses | Group-Object -Property { ([string]$_.id -split '/')[0] })) {
                $Own = @($Device.Group | Where-Object { $_.id -eq "$($Device.Name)/$PolicyGuid" } | ForEach-Object { $_.body.value } | Where-Object { $_.state -eq 'conflict' } | Sort-Object -Property setting -Unique)
                foreach ($State in $Own) {
                    $Partners = foreach ($Response in @($Device.Group | Where-Object { $_.id -ne "$($Device.Name)/$PolicyGuid" })) {
                        if (@($Response.body.value | Where-Object { $_.state -eq 'conflict' -and $_.setting -eq $State.setting }).Count -gt 0) {
                            $OtherNames[([string]$Response.id -split '/')[1]]
                        }
                    }
                    # settingName reads Windows10GeneralConfiguration.DefenderScanMaxCpu; keep the setting part
                    $SettingName = if ($State.settingName) { $State.settingName -replace '^.*\.', '' } else { $State.setting }
                    & $AddConflict $SettingName @($Partners) -CountDevice
                }
            }
            return ([HttpResponseContext]@{
                    StatusCode = [System.Net.HttpStatusCode]::OK
                    Body       = @{
                        Results = [ordered]@{
                            settings           = @(foreach ($Setting in $Settings.Values) {
                                    [PSCustomObject]@{
                                        settingName         = $Setting.settingName
                                        conflictDevices     = $Setting.conflictDevices
                                        conflictingPolicies = @(foreach ($Name in $Setting.conflictingPolicies) { [PSCustomObject]@{ name = $Name } })
                                    }
                                })
                            conflictDevices    = $ConflictDevices.Count
                            partnerIds         = @()
                            unexplainedDevices = 0
                        }
                    }
                })
        }

        # Policies to check against this one's devices: id -> name and the setting definitions both policies set
        $Candidates = [ordered]@{}
        $SettingReport = "$ReportBase/getConfigurationPolicySettingsDeviceSummaryReport"
        $CatalogLookup = $PolicyBaseTypeName -eq $CatalogType -and $ConflictDevices.Count -gt 0
        if ($CatalogLookup -and $Detail -eq 'conflicts') {
            # The setting report names a setting by its definition display name; this policy's definitions
            # translate those names to the ids other policies are matched on
            $OwnNames = @{}
            $Own = New-GraphGetRequest -uri "https://graph.microsoft.com/beta/deviceManagement/configurationPolicies('$PolicyGuid')?`$expand=settings(`$expand=settingDefinitions)&`$select=id,name" -tenantid $TenantFilter
            if ($null -eq $Own.settings) { throw 'Intune returned the policy without its settings' }
            # the expansion can carry definitions the policy does not configure; only configured ones can conflict
            $OwnConfigured = Get-CIPPIntuneSettingDefinitionId -Settings $Own.settings
            foreach ($Definition in @($Own.settings.settingDefinitions)) {
                if ($OwnConfigured.Contains([string]$Definition.id)) { $OwnNames[[string]$Definition.id] = [string]$Definition.displayName }
            }
            # a setting without its name could never be matched to the setting report
            foreach ($DefinitionId in $OwnConfigured) {
                if (-not $OwnNames[$DefinitionId]) { throw "Intune returned the policy without the name of its setting $DefinitionId" }
            }

            # Only a policy that itself has devices in conflict can be the other side of one
            $InConflict = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::OrdinalIgnoreCase)
            foreach ($Row in (Get-CIPPIntuneReportRows -TenantFilter $TenantFilter -Uri "$ReportBase/getConfigurationPolicyNonComplianceSummaryReport" -Filter "(PolicyBaseTypeName eq '$CatalogType')")) {
                if ([int64]$Row.NumberOfConflictDevices -gt 0) { [void]$InConflict.Add([string]$Row.PolicyId) }
            }
            # The reports keep listing a deleted policy, and Graph answers a lookup of one with a 400
            # ponytail: settings catalog against settings catalog only; a collision with a profile of another type stays unpaired.
            $FoundSelf = $false
            $Requests = foreach ($Policy in @(New-GraphGetRequest -uri "https://graph.microsoft.com/beta/deviceManagement/configurationPolicies?`$select=id" -tenantid $TenantFilter)) {
                if ($Policy.id -eq $PolicyGuid) { $FoundSelf = $true; continue }
                if (-not $InConflict.Contains([string]$Policy.id)) { continue }
                [PSCustomObject]@{ id = $Policy.id; method = 'GET'; url = "/deviceManagement/configurationPolicies('$($Policy.id)')?`$expand=settings&`$select=id,name" }
            }
            # a list without the policy just read is incomplete, and would leave real partners out
            if (-not $FoundSelf) { throw 'the policy list from Intune was incomplete' }
            foreach ($Response in @((& $ReadBulk -Requests @($Requests)).Values)) {
                if ($null -eq $Response.body.settings) { throw "Intune returned policy $($Response.id) without its settings" }
                $Shared = [System.Collections.Generic.HashSet[string]]::new()
                foreach ($DefinitionId in (Get-CIPPIntuneSettingDefinitionId -Settings $Response.body.settings)) {
                    if ($OwnNames.ContainsKey($DefinitionId)) { [void]$Shared.Add($DefinitionId) }
                }
                if ($Shared.Count -gt 0) { $Candidates[[string]$Response.id] = @{ name = $Response.body.name; shared = $Shared } }
            }
        } elseif ($CatalogLookup) {
            foreach ($Id in $PartnerGuids) { $Candidates[$Id] = @{} }
        }

        # A candidate counts only when it is itself in conflict on one of this policy's conflicting devices
        $Explained = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::OrdinalIgnoreCase)
        foreach ($Id in @($Candidates.Keys)) {
            $Overlap = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::OrdinalIgnoreCase)
            foreach ($Row in (Get-CIPPIntuneReportRows -TenantFilter $TenantFilter -Uri $DeviceReport -Filter "(PolicyId eq '$Id')" -OrderBy @('DeviceName'))) {
                if ($Row.ReportStatus -eq 'Conflict' -and $ConflictDevices.Contains([string]$Row.IntuneDeviceId)) { [void]$Overlap.Add([string]$Row.IntuneDeviceId) }
            }
            $Candidates[$Id].devices = $Overlap.Count
            $Candidates[$Id].overlap = $Overlap
            $Explained.UnionWith($Overlap)
        }

        if ($Detail -eq 'conflicts') {
            # A setting is failing when this policy's setting report or the partner's counts conflict devices on
            # it: Intune can report a conflict on one side only. Names are compared with -eq, since display
            # names can carry invisible characters a hashtable key would not ignore.
            $Settings = [System.Collections.Generic.List[object]]::new()
            if ($CatalogLookup) {
                foreach ($Row in (Get-CIPPIntuneReportRows -TenantFilter $TenantFilter -Uri $SettingReport -Filter "(PolicyId eq '$PolicyGuid')" -OrderBy @('SettingName'))) {
                    if ([int64]$Row.NumberOfConflictDevices -gt 0) {
                        $Settings.Add([PSCustomObject]@{ settingName = [string]$Row.SettingName; conflictingPolicies = [System.Collections.Generic.List[object]]::new() })
                    }
                }
            }
            $OwnFailing = $Settings.Count
            foreach ($Id in @($Candidates.Keys)) {
                $Candidate = $Candidates[$Id]
                if ($Candidate.devices -le 0) { continue }
                $PartnerFailing = @(foreach ($Row in (Get-CIPPIntuneReportRows -TenantFilter $TenantFilter -Uri $SettingReport -Filter "(PolicyId eq '$Id')" -OrderBy @('SettingName'))) {
                        if ([int64]$Row.NumberOfConflictDevices -gt 0) { [string]$Row.SettingName }
                    })
                foreach ($DefinitionId in $Candidate.shared) {
                    $DisplayName = $OwnNames[$DefinitionId]
                    $Setting = $null
                    for ($Index = 0; $Index -lt $Settings.Count; $Index++) {
                        if ($Settings[$Index].settingName -eq $DisplayName) { $Setting = $Settings[$Index]; break }
                    }
                    if (-not $Setting) {
                        $Flagged = $false
                        foreach ($Name in $PartnerFailing) { if ($Name -eq $DisplayName) { $Flagged = $true; break } }
                        if (-not $Flagged) { continue }
                        $Setting = [PSCustomObject]@{ settingName = $DisplayName; conflictingPolicies = [System.Collections.Generic.List[object]]::new() }
                        $Settings.Add($Setting)
                    } elseif ($Index -ge $OwnFailing) {
                        # a row another partner added: this partner has to count the setting as failing too
                        $Flagged = $false
                        foreach ($Name in $PartnerFailing) { if ($Name -eq $DisplayName) { $Flagged = $true; break } }
                        if (-not $Flagged) { continue }
                    }
                    # two definitions can share a display name; the partner is named once per row
                    $Listed = $false
                    foreach ($Partner in $Setting.conflictingPolicies) { if ($Partner.id -eq $Id) { $Listed = $true; break } }
                    if (-not $Listed) { $Setting.conflictingPolicies.Add([PSCustomObject]@{ id = $Id; name = $Candidate.name; devices = $Candidate.devices }) }
                    $Candidate.paired = $true
                }
            }
            # A policy in conflict on the same devices, but on no setting either report counts as failing, is
            # not named, so its devices stay unexplained
            $Explained.Clear()
            foreach ($Id in @($Candidates.Keys)) { if ($Candidates[$Id].paired) { $Explained.UnionWith($Candidates[$Id].overlap) } }
            $Results = [ordered]@{
                settings           = @($Settings)
                conflictDevices    = $ConflictDevices.Count
                partnerIds         = @(foreach ($Id in $Candidates.Keys) { if ($Candidates[$Id].paired) { $Id } })
                unexplainedDevices = $ConflictDevices.Count - $Explained.Count
            }
        } else {
            # The device report keeps listing a deleted policy under the name it had, so a conflicting device
            # no current policy explains is checked for one
            $DeletedPolicies = [System.Collections.Generic.List[string]]::new()
            $Unexplained = @(if ($CatalogLookup) { foreach ($DeviceId in $ConflictDevices) { if (-not $Explained.Contains($DeviceId)) { $DeviceId } } })
            if ($Unexplained.Count -gt 0) {
                $Existing = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::OrdinalIgnoreCase)
                foreach ($Policy in @(New-GraphGetRequest -uri "https://graph.microsoft.com/beta/deviceManagement/configurationPolicies?`$select=id" -tenantid $TenantFilter)) {
                    [void]$Existing.Add([string]$Policy.id)
                }
                $Missing = @{}
                foreach ($DeviceId in $Unexplained) {
                    foreach ($Row in (Get-CIPPIntuneReportRows -TenantFilter $TenantFilter -Uri "$ReportBase/getConfigurationPoliciesReportForDevice" -Filter "(PolicyBaseTypeName eq '$CatalogType') and (IntuneDeviceId eq '$DeviceId')")) {
                        $Id = [string]$Row.PolicyId
                        if ($Id -and -not $Existing.Contains($Id)) { $Missing[$Id] = [string]($Row.PolicyName ?? $Id) }
                    }
                }
                # A policy missing from the list is only called deleted once Graph refuses it by id as well (a 400,
                # which Intune also gives for other failures): neither an incomplete list nor a refused lookup is
                # enough alone
                $Lookups = & $ReadBulk -AlsoAccept 400, 404 -Requests @(foreach ($Id in $Missing.Keys) {
                        if (-not [guid]::TryParse($Id, [ref]$ParsedId)) { throw "Intune reported a policy id that cannot be looked up: $Id" }
                        [PSCustomObject]@{ id = $Id; method = 'GET'; url = "/deviceManagement/configurationPolicies('$Id')?`$select=id" }
                    })
                foreach ($Id in @($Lookups.Keys)) { if ([int]$Lookups[$Id].status -ge 300) { $DeletedPolicies.Add($Missing[$Id]) } }
            }
            $Results = [ordered]@{
                deletedPolicies = @($DeletedPolicies | Sort-Object -Unique)
                devicesChecked  = $Unexplained.Count
            }
        }
    } catch {
        return ([HttpResponseContext]@{
                StatusCode = [System.Net.HttpStatusCode]::InternalServerError
                Body       = @{ Results = "Failed to look up the conflicting policies: $((Get-CippException -Exception $_).NormalizedError)" }
            })
    }

    return ([HttpResponseContext]@{
            StatusCode = [System.Net.HttpStatusCode]::OK
            Body       = @{ Results = $Results }
        })
}
