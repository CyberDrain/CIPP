BeforeAll {
    $RepoRoot = Split-Path -Parent (Split-Path -Parent (Split-Path -Parent $PSCommandPath))

    function Test-CIPPStandardLicense { param($StandardName, $TenantFilter, $Preset, [switch]$SkipLog) }
    function Get-CIPPTokenPrewarm { param($TenantFilter) }
    function Write-LogMessage { param($API, $tenant, $message, $sev, $LogData) }
    function Get-CippException { param($Exception) }
    function Set-CIPPDBCacheExoTransportRules { param($TenantFilter, $QueueId) }
    function Set-CIPPDBCacheUsers { param($TenantFilter, $QueueId) }
    function Set-CIPPDBCacheMFAState { param($TenantFilter, $QueueId, [switch]$OnDemand) }

    . (Join-Path $RepoRoot 'Modules/CIPPCore/Public/Get-CIPPDBCacheSchedule.ps1')
    . (Join-Path $RepoRoot 'Modules/CIPPActivityTriggers/Public/Entrypoints/Activity Triggers/Push-CIPPDBCacheData.ps1')
    . (Join-Path $RepoRoot 'Modules/CIPPActivityTriggers/Public/Entrypoints/Activity Triggers/CIPPDBCache/Push-ExecCIPPDBCache.ps1')
}

Describe 'Push-CIPPDBCacheData' {
    BeforeEach {
        Mock Write-LogMessage {}
        Mock Test-CIPPStandardLicense { $Preset -ne 'Exchange' }
        Mock Get-CIPPTokenPrewarm { @{ Graph = $true; Exchange = $true; SharePoint = $true } }
    }

    It 'drops every Exchange task when the tenant has no Exchange license, checking each preset once' {
        $Tasks = Push-CIPPDBCacheData -Item @{ TenantFilter = 'contoso.com'; QueueId = 'q' }
        $Names = @($Tasks | ForEach-Object { $_.CollectionType ?? $_.Name })

        $Names | Should -Not -Contain 'ExchangeConfig'
        $Names | Should -Not -Contain 'ExchangeData'
        $Names | Should -Not -Contain 'Mailboxes'
        $Names[0..2] | Should -Be @('CopilotUsage', 'Graph', 'MFAState')
        # The nightly run never starts work reserved for a user or API sync
        @($Tasks.OnDemand | Where-Object { $_ }).Count | Should -Be 0
        ($Tasks | Where-Object Name -EQ 'SPOSites').QueueName | Should -Be 'DB Cache SPOSites - contoso.com'
        Should -Invoke Test-CIPPStandardLicense -Times 1 -Exactly -ParameterFilter { $Preset -eq 'SharePoint' }
    }

    It 'queues nothing when CIPP cannot get a Graph token' {
        Mock Get-CIPPTokenPrewarm { @{ Graph = $false; Exchange = $false; SharePoint = $false } }
        @(Push-CIPPDBCacheData -Item @{ TenantFilter = 'contoso.com'; QueueId = 'q' }).Count | Should -Be 0
        Should -Invoke Test-CIPPStandardLicense -Times 0
        Should -Invoke Write-LogMessage -Times 0
    }

    It 'drops only the <Service> groups when CIPP cannot get a <Service> token' -ForEach @(
        @{ Service = 'Exchange'; Dropped = @('ExchangeConfig', 'ExchangeData', 'Mailboxes', 'DefenderForOffice365') }
        @{ Service = 'SharePoint'; Dropped = @('SharePoint', 'SPOSites', 'SharePointSiteUsage') }
    ) {
        Mock Test-CIPPStandardLicense { $true }
        Mock Get-CIPPTokenPrewarm { $Access = @{ Graph = $true; Exchange = $true; SharePoint = $true }; $Access[$Service] = $false; $Access }
        $Names = @(Push-CIPPDBCacheData -Item @{ TenantFilter = 'contoso.com'; QueueId = 'q' } | ForEach-Object { $_.CollectionType ?? $_.Name })

        foreach ($Name in $Dropped) { $Names | Should -Not -Contain $Name }
        $Names | Should -Contain 'Graph'
        $Names | Should -Contain 'Teams'
        $Names.Count | Should -Be ((Get-CIPPDBCacheSchedule).Count - $Dropped.Count)
    }
}

Describe 'Push-ExecCIPPDBCache single type' {
    BeforeEach {
        Mock Write-LogMessage {}
        Mock Set-CIPPDBCacheExoTransportRules {}
        Mock Set-CIPPDBCacheUsers {}
        Mock Test-CIPPStandardLicense { $false }
    }

    It 'skips a type in a licensed group when the tenant lacks that license' {
        $Result = Push-ExecCIPPDBCache -Item @{ Name = 'ExoTransportRules'; TenantFilter = 'contoso.com' }

        $Result | Should -BeLike 'Skipped ExoTransportRules*no Exchange license'
        Should -Invoke Set-CIPPDBCacheExoTransportRules -Times 0
    }

    It 'runs a type that needs no license without checking' {
        Push-ExecCIPPDBCache -Item @{ Name = 'Users'; TenantFilter = 'contoso.com' } | Should -BeLike 'Successfully*'

        Should -Invoke Set-CIPPDBCacheUsers -Times 1
        Should -Invoke Test-CIPPStandardLicense -Times 0
    }

    It 'passes OnDemand to a collector that takes it only when the sync asked for it' {
        Mock Set-CIPPDBCacheMFAState {}

        $null = Push-ExecCIPPDBCache -Item @{ Name = 'MFAState'; TenantFilter = 'contoso.com'; QueueId = 'q'; OnDemand = $true }
        $null = Push-ExecCIPPDBCache -Item @{ Name = 'MFAState'; TenantFilter = 'contoso.com'; QueueId = 'q' }
        $null = Push-ExecCIPPDBCache -Item @{ Name = 'Users'; TenantFilter = 'contoso.com'; OnDemand = $true }

        Should -Invoke Set-CIPPDBCacheMFAState -Times 1 -Exactly -ParameterFilter { $OnDemand }
        Should -Invoke Set-CIPPDBCacheMFAState -Times 1 -Exactly -ParameterFilter { -not $OnDemand }
        Should -Invoke Set-CIPPDBCacheUsers -Times 1 -Exactly
    }
}

Describe 'Get-CIPPDBCacheSchedule Global Secure Access' {
    It 'collects both Global Secure Access caches nightly with the Entra ID P1 group' {
        $Schedule = Get-CIPPDBCacheSchedule
        $Schedule.ConditionalAccess.License | Should -Be 'Entra'
        $Schedule.ConditionalAccess.Types | Should -Contain 'NetworkAccess'
        $Schedule.ConditionalAccess.Types | Should -Contain 'NetworkAccessFiltering'
    }

    It 'collects Defender CVEs only on tenants with vulnerability management' {
        (Get-CIPPDBCacheSchedule).Defender.License | Should -Be 'DefenderVulnerabilityManagement'
    }
}

Describe 'Get-CIPPDBCacheSchedule license presets' {
    It 'names only presets Test-CIPPStandardLicense accepts' {
        # A preset missing from the ValidateSet fails parameter binding, so the collector never
        # runs and every baseline on that cache grades against stale rows.
        $Root = Split-Path -Parent (Split-Path -Parent (Split-Path -Parent $PSCommandPath))
        $LicenseAst = [System.Management.Automation.Language.Parser]::ParseFile((Join-Path $Root 'Modules/CIPPCore/Public/Functions/Test-CIPPStandardLicense.ps1'), [ref]$null, [ref]$null)
        $PresetParam = $LicenseAst.FindAll({ param($Node) $Node -is [System.Management.Automation.Language.ParameterAst] -and $Node.Name.VariablePath.UserPath -eq 'Preset' }, $true)[0]
        $Allowed = @($PresetParam.Attributes.Where({ $_.TypeName.Name -eq 'ValidateSet' })[0].PositionalArguments.Value)
        $Used = [regex]::Matches((Get-Content (Join-Path $Root 'Modules/CIPPCore/Public/Get-CIPPDBCacheSchedule.ps1') -Raw), "License\s*=\s*'([^']+)'").ForEach({ $_.Groups[1].Value }) | Select-Object -Unique
        @($Used).Count | Should -BeGreaterThan 0
        @($Used.Where({ $Allowed -notcontains $_ })) | Should -BeNullOrEmpty
    }
}
