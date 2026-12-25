BeforeAll {
    $RepoRoot = Split-Path -Parent (Split-Path -Parent (Split-Path -Parent $PSCommandPath))

    function Assert-CIPPMicrosoftHost { param($Uri) }
    function Get-AuthorisedRequest { param($Uri, $TenantID) $true }
    function Get-GraphToken { param($tenantid, $scope, $AsApp, $SkipCache, [switch]$UseCertificate) @{ Authorization = 'Bearer test' } }
    function Get-CippUserAgent { param([switch]$SharePoint) 'test' }
    function Invoke-CIPPRestMethod { param($Uri, $Method, $Headers, $ContentType, $ResponseHeadersVariable) }
    function Get-CippException { param($Exception) }
    function Write-LogMessage { param($API, $tenant, $message, $sev, $LogData) }
    function Add-CIPPDbItem {
        [CmdletBinding()]
        param(
            [string]$TenantFilter,
            [string]$Type,
            [Parameter(ValueFromPipeline)][AllowNull()][AllowEmptyCollection()]$InputObject,
            [switch]$AddCount,
            [switch]$ClearOnEmpty
        )
        begin { $script:Write = @{ TenantFilter = $TenantFilter; Type = $Type; AddCount = $AddCount.IsPresent; ClearOnEmpty = $ClearOnEmpty.IsPresent; Rows = [System.Collections.Generic.List[object]]::new() } }
        process { if ($null -ne $InputObject) { $script:Write.Rows.Add($InputObject) } }
    }

    foreach ($File in 'Get-CIPPDBCacheSchedule.ps1', 'Test-CIPPCacheCapabilityError.ps1', 'New-GraphGetRequest.ps1', 'Get-CIPPDefenderDetectionRule.ps1') {
        . (Get-ChildItem -Path (Join-Path $RepoRoot 'Modules') -Recurse -Filter $File -File | Select-Object -First 1 -ExpandProperty FullName)
    }
    . (Join-Path $RepoRoot 'Modules/CIPPDB/Public/DBCache/Set-CIPPDBCacheDefenderDetectionRules.ps1')

    $script:ListUri = 'https://graph.microsoft.com/v1.0/security/rules/detectionRules'
    $script:Sentence = "CIPP can't read this tenant's custom detections yet. Refresh the tenant's permissions (CPV), then try again. A new permission can take up to an hour to work."

    function New-Rule ($Id, [hashtable]$Change = @{}) {
        $Rule = @{
            '@odata.type'        = '#microsoft.graph.security.detectionRule'
            id                   = $Id
            displayName          = "Rule $Id"
            description          = 'Finds mail forwarded outside'
            status               = 'enabled'
            createdBy            = 'admin@contoso.com'
            createdDateTime      = '2026-12-01T10:00:00Z'
            lastModifiedBy       = 'admin@contoso.com'
            lastModifiedDateTime = '2026-12-02T10:00:00Z'
            queryCondition       = @{ queryText = "EmailEvents`n| where Subject == 'x'" }
            schedule             = @{ frequency = 'PT1H' }
            detectionAction      = @{
                alertTemplate    = @{ title = 'Alert title'; description = 'Alert text'; severity = 'high'; entityMappings = @{} }
                automatedActions = $null
            }
        }
        foreach ($Key in $Change.Keys) { $Rule[$Key] = $Change[$Key] }
        $Rule | ConvertTo-Json -Depth 10 | ConvertFrom-Json
    }
    function Set-Page ($Uri, $Rules, $NextLink) {
        $Page = [pscustomobject]@{ value = @($Rules) }
        if ($NextLink) { $Page | Add-Member -NotePropertyName '@odata.nextLink' -NotePropertyValue $NextLink }
        $script:Pages[$Uri] = $Page
    }
    function New-Refusal ($Message) {
        $Record = [System.Management.Automation.ErrorRecord]::new([System.Net.Http.HttpRequestException]::new('Response status code does not indicate success: 403 (Forbidden).'), 'WebCmdletWebResponseException', 'InvalidOperation', $null)
        $Record.ErrorDetails = [System.Management.Automation.ErrorDetails]::new((@{ error = @{ code = 'Forbidden'; message = $Message } } | ConvertTo-Json))
        $Record
    }
    function Invoke-FakeGraph ($Uri) {
        $script:Calls.Add("$Uri")
        $Page = $script:Pages["$Uri"]
        if ($null -eq $Page) { throw "Unexpected request $Uri" }
        if ($Page -is [System.Management.Automation.ErrorRecord]) { throw $Page }
        $Page
    }
}

Describe 'Get-CIPPDefenderDetectionRule' {
    BeforeEach {
        $script:Calls = [System.Collections.Generic.List[string]]::new()
        $script:Pages = @{}
        Mock Invoke-CIPPRestMethod { Invoke-FakeGraph $Uri }
        Mock Get-GraphToken { @{ Authorization = 'Bearer test' } }
    }

    It 'reads v1.0 with the app token, without $top, and follows every page' {
        Set-Page $script:ListUri @((New-Rule 'a'), (New-Rule 'b')) 'https://graph.microsoft.com/v1.0/next'
        Set-Page 'https://graph.microsoft.com/v1.0/next' @((New-Rule 'c'))
        $Rules = @(Get-CIPPDefenderDetectionRule -TenantFilter 'contoso.com')
        $script:Calls | Should -Be @($script:ListUri, 'https://graph.microsoft.com/v1.0/next')
        $Rules.id | Should -Be @('a', 'b', 'c')
        Should -Invoke Get-GraphToken -Times 1 -Exactly -ParameterFilter { $tenantid -ceq 'contoso.com' -and $AsApp -eq $true }
    }

    It 'returns nothing for a tenant without rules' {
        Set-Page $script:ListUri @()
        @(Get-CIPPDefenderDetectionRule -TenantFilter 'contoso.com').Count | Should -Be 0
    }

    It 'keeps the definition and status and drops the rest' {
        Set-Page $script:ListUri @((New-Rule 'a'))
        $Rule = @(Get-CIPPDefenderDetectionRule -TenantFilter 'contoso.com')[0]
        @($Rule.Keys | Sort-Object) | Should -Be @('alertDescription', 'alertTitle', 'automaticActions', 'createdBy', 'createdDateTime', 'displayName', 'frequency', 'id', 'lastModifiedBy', 'lastModifiedDateTime', 'queryText', 'runs', 'severity', 'state', 'status', 'whatItDoes')
        $Rule.displayName | Should -Be 'Rule a'
        $Rule.whatItDoes | Should -Be 'Finds mail forwarded outside'
        $Rule.severity | Should -Be 'high'
        $Rule.status | Should -Be 'enabled'
        $Rule.queryText | Should -Be "EmailEvents`n| where Subject == 'x'"
        $Rule.createdBy | Should -Be 'admin@contoso.com'
    }

    It 'labels the status <Status> as <State>' -ForEach @(
        @{ Status = 'enabled'; State = 'On' }
        @{ Status = 'disabled'; State = 'Off' }
        @{ Status = 'autoDisabled'; State = 'Switched off by Microsoft' }
        @{ Status = 'somethingNew'; State = 'somethingNew' }
    ) {
        Set-Page $script:ListUri @((New-Rule 'a' @{ status = $Status }))
        @(Get-CIPPDefenderDetectionRule -TenantFilter 'contoso.com')[0].state | Should -BeExactly $State
    }

    It 'labels the frequency <Frequency> as <Runs>' -ForEach @(
        @{ Frequency = 'PT0S'; Runs = 'Near real time' }
        @{ Frequency = 'PT1H'; Runs = 'Every hour' }
        @{ Frequency = 'PT3H'; Runs = 'Every 3 hours' }
        @{ Frequency = 'PT12H'; Runs = 'Every 12 hours' }
        @{ Frequency = 'PT24H'; Runs = 'Every 24 hours' }
        @{ Frequency = 'P1D'; Runs = 'Every 24 hours' }
        @{ Frequency = 'PT5M'; Runs = 'PT5M' }
    ) {
        Set-Page $script:ListUri @((New-Rule 'a' @{ schedule = @{ frequency = $Frequency } }))
        @(Get-CIPPDefenderDetectionRule -TenantFilter 'contoso.com')[0].runs | Should -BeExactly $Runs
    }

    It 'describes a rule by its alert when it has no description of its own' {
        Set-Page $script:ListUri @((New-Rule 'a' @{ description = '' }))
        @(Get-CIPPDefenderDetectionRule -TenantFilter 'contoso.com')[0].whatItDoes | Should -Be 'Alert text'
    }

    It 'says whether the rule acts on its own: <Case>' -ForEach @(
        @{ Case = 'no action set'; Actions = $null; Expected = $false }
        @{ Case = 'an empty action set'; Actions = @{ '@odata.type' = '#microsoft.graph.security.automatedActionSet'; isolateDevices = @(); blockFiles = $null }; Expected = $false }
        @{ Case = 'one action'; Actions = @{ '@odata.type' = '#microsoft.graph.security.automatedActionSet'; isolateDevices = @(@{ deviceIdColumn = 'DeviceId' }) }; Expected = $true }
    ) {
        Set-Page $script:ListUri @((New-Rule 'a' @{ detectionAction = @{ alertTemplate = @{ severity = 'low' }; automatedActions = $Actions } }))
        @(Get-CIPPDefenderDetectionRule -TenantFilter 'contoso.com')[0].automaticActions | Should -BeExactly $Expected
    }

    It 'keeps what the baseline compares, and leaves out every empty list and identifier' {
        $Action = @{
            organizationalScope = @{ deviceGroups = @('Servers') }
            alertTemplate       = @{
                title              = 'Alert title'
                description        = 'Alert text'
                severity           = 'high'
                recommendedActions = 'Look'
                customDetails      = @{ Sender = 'SenderFromAddress' }
                tactics            = @(@{ tactic = 'Persistence'; techniques = @(@{ technique = 'T1098'; subTechniques = @() }) }, @{ tactic = 'Execution'; techniques = @() })
                entityMappings     = @{ hosts = @(); accounts = @(@{ aadUserIdColumn = 'AccountObjectId'; sidColumn = ''; upnColumn = 'AccountUpn' }); ips = @(); mailClusters = @() }
            }
            automatedActions    = @{ isolateDevices = @(@{ deviceIdColumn = 'DeviceId' }); blockFiles = @(); somethingNewActions = @(@{ x = 'y' }) }
        }
        Set-Page $script:ListUri @((New-Rule 'a' @{ detectionAction = $Action }))
        $Rule = @(Get-CIPPDefenderDetectionRule -TenantFilter 'contoso.com')[0]
        $Rule.recommendedActions | Should -BeExactly 'Look'
        $Rule.deviceGroups | Should -Be @('Servers')
        @($Rule.automatedActionNames | Sort-Object) | Should -Be @('isolateDevices', 'somethingNewActions')
        $Rule.automaticActions | Should -BeTrue
        ConvertTo-Json $Rule.customDetails -Compress | Should -BeExactly '{"Sender":"SenderFromAddress"}'
        $Rule.tactics.tactic | Should -Be @('Persistence', 'Execution')
        @($Rule.entityMappings.Keys) | Should -Be @('accounts')
        $Rule.entityMappings.accounts[0].upnColumn | Should -BeExactly 'AccountUpn'
    }

    It 'leaves the new fields out of a rule that has nothing in them' {
        Set-Page $script:ListUri @((New-Rule 'a'))
        $Rule = @(Get-CIPPDefenderDetectionRule -TenantFilter 'contoso.com')[0]
        foreach ($Name in 'recommendedActions', 'tactics', 'entityMappings', 'customDetails', 'automatedActionNames', 'deviceGroups') { $Rule.Keys | Should -Not -Contain $Name }
        $Rule.Keys | Should -Contain 'alertTitle'
    }

    It 'turns the missing permission into one sentence: <Case>' -ForEach @(
        @{ Case = 'the app-only refusal'; Message = 'Missing application roles. API required roles: CustomDetection.ReadWrite.All,CustomDetection.Read.All, application roles: SecurityAlert.ReadWrite.All,Place.Read.All' }
        @{ Case = 'the delegated refusal'; Message = 'Missing application scopes. API required scopes: CustomDetection.ReadWrite.All,CustomDetection.Read.All, application scopes: AllProfiles.Manage' }
        @{ Case = 'a refusal naming only the permission'; Message = 'The application needs CustomDetection.ReadWrite.All.' }
        @{ Case = 'a refusal that lists no permission name'; Message = 'Missing application roles. API required roles: something else' }
    ) {
        $script:Pages[$script:ListUri] = New-Refusal $Message
        { @(Get-CIPPDefenderDetectionRule -TenantFilter 'contoso.com') } | Should -Throw -ExpectedMessage $script:Sentence
    }

    It 'leaves any other refusal as Microsoft sent it' {
        $script:Pages[$script:ListUri] = New-Refusal 'Insufficient privileges to complete the operation.'
        { @(Get-CIPPDefenderDetectionRule -TenantFilter 'contoso.com') } | Should -Throw -ExpectedMessage 'Insufficient privileges to complete the operation.'
    }

    It 'throws when a later page fails, so no partial list is used' {
        Set-Page $script:ListUri @((New-Rule 'a')) 'https://graph.microsoft.com/v1.0/next'
        $script:Pages['https://graph.microsoft.com/v1.0/next'] = New-Refusal 'Something went wrong'
        { @(Get-CIPPDefenderDetectionRule -TenantFilter 'contoso.com') } | Should -Throw '*Something went wrong*'
    }

    It 'throws when a rule has no id' {
        Set-Page $script:ListUri @((New-Rule $null))
        { @(Get-CIPPDefenderDetectionRule -TenantFilter 'contoso.com') } | Should -Throw '*without an id*'
    }
}

Describe 'Set-CIPPDBCacheDefenderDetectionRules' {
    BeforeEach {
        $script:Write = $null
        $script:Calls = [System.Collections.Generic.List[string]]::new()
        $script:Pages = @{}
        Mock Invoke-CIPPRestMethod { Invoke-FakeGraph $Uri }
        Mock Get-GraphToken { @{ Authorization = 'Bearer test' } }
        Mock Write-LogMessage {}
        Mock Get-CippException { @{ NormalizedError = $Exception.Exception.Message } }
    }

    It 'replaces the full set even when rules remain so a quick resync clears recent removals' {
        Set-Page $script:ListUri @((New-Rule 'a'), (New-Rule 'b'))
        Set-CIPPDBCacheDefenderDetectionRules -TenantFilter 'contoso.com'
        $script:Write.TenantFilter | Should -Be 'contoso.com'
        $script:Write.Type | Should -Be 'DefenderDetectionRules'
        $script:Write.AddCount | Should -BeTrue
        $script:Write.ClearOnEmpty | Should -BeTrue
        $script:Write.Rows.id | Should -Be @('a', 'b')
    }

    It 'writes a zero count for a tenant without rules' {
        Set-Page $script:ListUri @()
        Set-CIPPDBCacheDefenderDetectionRules -TenantFilter 'contoso.com'
        $script:Write.Rows.Count | Should -Be 0
        $script:Write.AddCount | Should -BeTrue
        $script:Write.ClearOnEmpty | Should -BeTrue
    }

    It 'writes nothing and fails with the plain sentence when the permission is missing' {
        $script:Pages[$script:ListUri] = New-Refusal 'Missing application roles. API required roles: CustomDetection.ReadWrite.All,CustomDetection.Read.All'
        { Set-CIPPDBCacheDefenderDetectionRules -TenantFilter 'contoso.com' } | Should -Throw -ExpectedMessage $script:Sentence
        $script:Write | Should -BeNullOrEmpty
        Should -Invoke Write-LogMessage -Times 1 -Exactly -ParameterFilter { $sev -eq 'Error' -and $message -like "*$($script:Sentence)" }
    }

    It 'skips a tenant that is not set up for the service without an error' {
        $script:Pages[$script:ListUri] = New-Refusal 'No active license found'
        { Set-CIPPDBCacheDefenderDetectionRules -TenantFilter 'contoso.com' } | Should -Not -Throw
        $script:Write | Should -BeNullOrEmpty
        Should -Invoke Write-LogMessage -Times 0 -Exactly -ParameterFilter { $sev -eq 'Error' }
    }
}

Describe 'DefenderDetectionRules registration' {
    It 'collects the type nightly behind the Defender XDR licence gate' {
        (Get-CIPPDBCacheSchedule).DefenderDetectionRules.License | Should -Be 'DefenderXDR'
        $Backend = (Get-Content (Join-Path $RepoRoot 'Config/CIPPDBCacheTypes.json') -Raw | ConvertFrom-Json).Where({ $_.type -eq 'DefenderDetectionRules' })
        $Frontend = (Get-Content (Join-Path $RepoRoot '../frontend/src/data/CIPPDBCacheTypes.json') -Raw | ConvertFrom-Json).Where({ $_.type -eq 'DefenderDetectionRules' })
        $Backend.Count | Should -Be 1
        ($Frontend | ConvertTo-Json -Compress) | Should -Be ($Backend | ConvertTo-Json -Compress)
        Get-Content (Join-Path $RepoRoot '../frontend/src/utils/cippdb-cache-categories.js') -Raw | Should -Match 'DefenderXDR:\s*\["DefenderDetectionRules"\]'
    }

    It 'asks for the one application permission and nothing wider' {
        $Manifest = Get-Content (Join-Path $RepoRoot 'Config/SAMManifest.json') -Raw | ConvertFrom-Json
        $Access = $Manifest.requiredResourceAccess.Where({ $_.resourceAppId -eq '00000003-0000-0000-c000-000000000000' }).resourceAccess
        $Access.Where({ $_.id -eq 'e0fd9c8d-a12e-4cc9-9827-20c8c3cd6fb8' }).type | Should -Be 'Role'
        # CustomDetection scopes and Read.All, and ThreatHunting in both forms
        $Unwanted = 'c34088fb-0649-4714-af0b-bcbfec155897', '673a007a-9e0f-4c97-b066-3c0164486909', 'b13ff42e-f321-4d7d-a462-141c46a1b832', 'dd98c7f5-2d42-42d3-a0e4-633161547251', 'b152eca8-ea73-4a48-8c98-1a6742673d99'
        $Access.Where({ $_.id -in $Unwanted }).Count | Should -Be 0
    }

    It 'keeps the live list out of the response cache in <File>' -ForEach @(
        @{ File = 'appsettings.Production.json' }
        @{ File = 'appsettings.Development.json' }
        @{ File = 'appsettings.Local.Development.json' }
    ) {
        Get-Content (Join-Path $RepoRoot "../build/config/$File") -Raw | Should -Match '"ListDefenderDetectionRules"'
    }
}
