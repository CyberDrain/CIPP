# SPBlockCopilotSiteIndexing: the hook picks the sites in scope that are not yet restricted from the
# site listing cache, and the executor restricts them in one Set-CIPPSPOSiteBulk batch.

BeforeAll {
    $script:RepoRoot = Split-Path -Parent (Split-Path -Parent (Split-Path -Parent $PSCommandPath))

    function Get-CIPPBaselineCacheRows { param($TenantFilter, $Type, $CollectorType, $CollectorArgs, $Fields) }
    function Set-CIPPSPOSiteBulk { param($TenantFilter, $Sites, $MaxConcurrency, $MaxRetries, [switch]$UseCertificate) }
    function Write-LogMessage { param($API, $tenant, $message, $Sev) }
    . (Join-Path $script:RepoRoot 'Modules/CIPPBaselines/Public/PrepareHooks/Get-CIPPBaselineSPBlockCopilotSiteIndexingState.ps1')
    . (Join-Path $script:RepoRoot 'Modules/CIPPBaselines/Public/Executors/Invoke-CIPPBaselineSPBlockCopilotSiteIndexing.ps1')

    $script:Tenant = 'contoso.onmicrosoft.com'
    function script:New-Site {
        param([string]$Name, $Restricted = $false, [string]$Archive = 'active', [string]$Url)
        [PSCustomObject]@{
            displayName             = $Name
            webUrl                  = $(if ($Url) { $Url } else { "https://contoso.sharepoint.com/sites/$Name" })
            archiveStatus           = $Archive
            isPersonalSite          = $false
            restrictedFromOrgSearch = $Restricted
        }
    }
    function script:New-Item {
        param($BlockAllSites, $SiteNamePattern)
        @{ Variables = [PSCustomObject]@{ BlockAllSites = $BlockAllSites; SiteNamePattern = $SiteNamePattern } }
    }
    $script:Definition = Get-Content (Join-Path $script:RepoRoot 'Config/BaselineStandards/SharePoint Standards/SPBlockCopilotSiteIndexing.json') -Raw | ConvertFrom-Json
}

Describe 'SPBlockCopilotSiteIndexing definition' {
    It 'grades an empty offender set, routes to its hook and executor and refreshes the site cache' {
        $script:Definition.name | Should -Be 'SPBlockCopilotSiteIndexing'
        @($script:Definition.expected.offenders).Count | Should -Be 0
        $script:Definition.prepare | Should -Be 'Get-CIPPBaselineSPBlockCopilotSiteIndexingState'
        $script:Definition.remediate.executor | Should -Be 'SPBlockCopilotSiteIndexing'
        $script:Definition.read.cacheType | Should -Be 'SharePointSiteUsage'
    }

    It 'blocks all sites by default and shows the name pattern only when that is off' {
        $script:Definition.variables.BlockAllSites.default | Should -BeTrue
        $script:Definition.variables.SiteNamePattern.condition.field | Should -Be 'BlockAllSites'
        $script:Definition.variables.SiteNamePattern.condition.compareValue | Should -BeFalse
    }
}

Describe 'Get-CIPPBaselineSPBlockCopilotSiteIndexingState' {
    BeforeEach {
        $script:Sites = @(
            (New-Site 'HR-Payroll'), (New-Site 'HR-Reviews' -Restricted $true), (New-Site 'Finance'), (New-Site 'Marketing' -Restricted $null)
        )
        Mock Get-CIPPBaselineCacheRows { $script:Sites }
    }

    It 'reads the site listing through the site usage collector' {
        $null = Get-CIPPBaselineSPBlockCopilotSiteIndexingState -Item (New-Item $true $null) -TenantFilter $script:Tenant
        Should -Invoke Get-CIPPBaselineCacheRows -Times 1 -Exactly -ParameterFilter { $Type -eq 'SharePointSiteListing' -and $CollectorType -eq 'SharePointSiteUsage' -and $Fields -contains 'restrictedFromOrgSearch' }
    }

    It 'reports No Data when the site cache is empty' {
        Mock Get-CIPPBaselineCacheRows { @() }
        $Prepared = Get-CIPPBaselineSPBlockCopilotSiteIndexingState -Item (New-Item $true $null) -TenantFilter $script:Tenant
        $Prepared.Current | Should -BeNullOrEmpty
        $Prepared.ConfigError | Should -BeNullOrEmpty
    }

    It 'flags every unrestricted site when all sites are blocked (<Case>)' -ForEach @(
        @{ Case = 'switch on'; Value = $true }
        @{ Case = 'switch saved as text'; Value = 'true' }
        @{ Case = 'switch never set'; Value = $null }
    ) {
        $Prepared = Get-CIPPBaselineSPBlockCopilotSiteIndexingState -Item (New-Item $Value 'HR-*') -TenantFilter $script:Tenant
        @($Prepared.Current.offenders) | Should -Be @('https://contoso.sharepoint.com/sites/Finance', 'https://contoso.sharepoint.com/sites/HR-Payroll', 'https://contoso.sharepoint.com/sites/Marketing')
        @($Prepared.Current.targets).Count | Should -Be 3
    }

    It 'flags only sites matching a name pattern when all sites is off' {
        $Prepared = Get-CIPPBaselineSPBlockCopilotSiteIndexingState -Item (New-Item $false 'hr-*') -TenantFilter $script:Tenant
        @($Prepared.Current.offenders) | Should -Be @('https://contoso.sharepoint.com/sites/HR-Payroll')
        $Prepared.Current.targets[0].displayName | Should -Be 'HR-Payroll'
    }

    It 'accepts several comma separated patterns' {
        $Prepared = Get-CIPPBaselineSPBlockCopilotSiteIndexingState -Item (New-Item $false ' HR-* , *nance ,') -TenantFilter $script:Tenant
        @($Prepared.Current.offenders) | Should -Be @('https://contoso.sharepoint.com/sites/Finance', 'https://contoso.sharepoint.com/sites/HR-Payroll')
    }

    It 'is compliant when no site matches the pattern' {
        $Prepared = Get-CIPPBaselineSPBlockCopilotSiteIndexingState -Item (New-Item $false 'Legal*') -TenantFilter $script:Tenant
        $Prepared.Current | Should -Not -BeNullOrEmpty
        @($Prepared.Current.offenders).Count | Should -Be 0
    }

    It 'reports a configuration problem when all sites is off and no pattern is set' {
        $Prepared = Get-CIPPBaselineSPBlockCopilotSiteIndexingState -Item (New-Item $false ' ') -TenantFilter $script:Tenant
        $Prepared.Current | Should -BeNullOrEmpty
        $Prepared.ConfigError | Should -BeTrue
        Should -Invoke Get-CIPPBaselineCacheRows -Times 0
    }

    It 'skips archived sites, OneDrive sites and the admin site' {
        $script:Sites = @(
            (New-Site 'Old' -Archive 'archived')
            (New-Site 'Admin' -Url 'https://contoso-admin.sharepoint.com')
            (New-Site 'Jane' -Url 'https://contoso-my.sharepoint.com/personal/jane')
            (New-Site 'NoUrl' -Url ' ').PSObject.Copy()
            (New-Site 'Keep')
        )
        $script:Sites[3].webUrl = $null
        $Prepared = Get-CIPPBaselineSPBlockCopilotSiteIndexingState -Item (New-Item $true $null) -TenantFilter $script:Tenant
        @($Prepared.Current.offenders) | Should -Be @('https://contoso.sharepoint.com/sites/Keep')
    }
}

Describe 'Invoke-CIPPBaselineSPBlockCopilotSiteIndexing' {
    BeforeEach {
        $script:Sent = $null
        Mock Write-LogMessage {}
        Mock Set-CIPPSPOSiteBulk { $script:Sent = $Sites; @($Sites | ForEach-Object { [PSCustomObject]@{ SiteUrl = $_.SiteUrl; Success = $true } }) }
        $script:Current = [PSCustomObject]@{
            targets = @(
                [PSCustomObject]@{ siteUrl = 'https://contoso.sharepoint.com/sites/a'; displayName = 'a' }
                [PSCustomObject]@{ siteUrl = 'https://contoso.sharepoint.com/sites/b'; displayName = 'b' }
            )
        }
    }

    It 'restricts each site in one certificate batch' {
        Invoke-CIPPBaselineSPBlockCopilotSiteIndexing -Remediate $null -TenantFilter $script:Tenant -Current $script:Current
        Should -Invoke Set-CIPPSPOSiteBulk -Times 1 -Exactly -ParameterFilter { $UseCertificate -eq $true }
        @($script:Sent).Count | Should -Be 2
        $script:Sent[1].SiteUrl | Should -Be 'https://contoso.sharepoint.com/sites/b'
        $script:Sent[1].Properties.RestrictContentOrgWideSearch | Should -BeTrue
        $script:Sent[1].Properties.RestrictContentOrgWideSearch | Should -BeOfType [bool]
        @($script:Sent[1].Properties.Keys) | Should -Be @('RestrictContentOrgWideSearch')
    }

    It 'does nothing without targets' {
        Invoke-CIPPBaselineSPBlockCopilotSiteIndexing -Remediate $null -TenantFilter $script:Tenant -Current ([PSCustomObject]@{ targets = @() })
        Should -Invoke Set-CIPPSPOSiteBulk -Times 0
    }

    It 'throws without site data' {
        { Invoke-CIPPBaselineSPBlockCopilotSiteIndexing -Remediate $null -TenantFilter $script:Tenant -Current $null } | Should -Throw '*no SharePoint site data*'
    }

    It 'continues past a partial failure and logs it once' {
        Mock Set-CIPPSPOSiteBulk { @([PSCustomObject]@{ SiteUrl = 'https://contoso.sharepoint.com/sites/a'; Success = $true }, [PSCustomObject]@{ SiteUrl = 'https://contoso.sharepoint.com/sites/b'; Success = $false; Error = 'denied' }) }
        { Invoke-CIPPBaselineSPBlockCopilotSiteIndexing -Remediate $null -TenantFilter $script:Tenant -Current $script:Current } | Should -Not -Throw
        Should -Invoke Write-LogMessage -Times 1 -Exactly -ParameterFilter { $Sev -eq 'Info' -and $message -like '*1 of 2*' }
        Should -Invoke Write-LogMessage -Times 1 -Exactly -ParameterFilter { $Sev -eq 'Error' -and $message -like '*sites/b: denied*' }
    }

    It 'throws when every write failed' {
        Mock Set-CIPPSPOSiteBulk { @($Sites | ForEach-Object { [PSCustomObject]@{ SiteUrl = $_.SiteUrl; Success = $false; Error = 'no licence' } }) }
        { Invoke-CIPPBaselineSPBlockCopilotSiteIndexing -Remediate $null -TenantFilter $script:Tenant -Current $script:Current } | Should -Throw '*all 2 site writes failed*no licence*'
    }
}
