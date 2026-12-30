BeforeAll {
    $RepoRoot = Split-Path -Parent (Split-Path -Parent (Split-Path -Parent $PSCommandPath))

    function Get-CIPPDomainAnalyser { param($TenantFilter) }
    function Get-CIPPTenantPartitionKey { param($TenantFilter) }
    function Get-CippTable { param($tablename) }
    function Get-CIPPAzDataTableEntity { [CmdletBinding()] param($TableName, $Filter) }
    function Add-CIPPAzDataTableEntity { param($TableName, $Entity, [switch]$Force) }
    function Write-AlertTrace { param($cmdletName, $tenantFilter, $data, [switch]$Append) }
    function Write-LogMessage { param($message, $API, $tenant, $sev, $LogData) }
    function Get-CippException { param($Exception) @{ NormalizedError = "$Exception" } }

    . (Join-Path $RepoRoot 'Modules/CIPPAlerts/Public/Alerts/Get-CIPPAlertNSRecordChanged.ps1')
}

Describe 'Get-CIPPAlertNSRecordChanged' {
    BeforeEach {
        $script:Stored = @()
        $script:DomainData = @([pscustomobject]@{ Domain = 'contoso.com'; NSRecords = @('NS2.Contoso.com.', 'ns1.contoso.com.') })
        $script:Alerts = $null
        $script:Saved = $null

        Mock Get-CIPPDomainAnalyser { $script:DomainData }
        Mock Get-CIPPTenantPartitionKey { @{ Primary = 'guid-1'; All = @('guid-1', 'tenant.onmicrosoft.com') } }
        Mock Get-CippTable { @{ TableName = $tablename } }
        Mock Get-CIPPAzDataTableEntity { $script:Stored }
        Mock Add-CIPPAzDataTableEntity { $script:Saved = @($Entity) }
        Mock Write-AlertTrace { $script:Alerts = @($data) }
        Mock Write-LogMessage {}
    }

    It 'records a baseline under the tenant id without alerting the first time a domain is seen' {
        Get-CIPPAlertNSRecordChanged -TenantFilter 'tenant.onmicrosoft.com'

        Should -Invoke Write-AlertTrace -Times 1 -Exactly
        $script:Alerts | Should -BeNullOrEmpty
        Should -Invoke Get-CIPPAzDataTableEntity -Times 1 -Exactly -ParameterFilter { $TableName -eq 'CacheNsRecords' -and $Filter -eq "PartitionKey eq 'guid-1'" }
        $script:Saved | Should -HaveCount 1
        $script:Saved[0].PartitionKey | Should -Be 'guid-1'
        $script:Saved[0].RowKey | Should -Be 'contoso.com'
        $script:Saved[0].NSRecords | Should -BeExactly 'ns1.contoso.com, ns2.contoso.com'
    }

    It 'alerts and moves the baseline when the name servers change' {
        $script:Stored = @([pscustomobject]@{ RowKey = 'contoso.com'; NSRecords = 'ns1.oldhost.net, ns2.oldhost.net' })

        Get-CIPPAlertNSRecordChanged -TenantFilter 'tenant.onmicrosoft.com'

        $script:Alerts | Should -HaveCount 1
        $script:Alerts[0].Domain | Should -Be 'contoso.com'
        $script:Alerts[0].PreviousRecords | Should -Be 'ns1.oldhost.net, ns2.oldhost.net'
        $script:Alerts[0].CurrentRecords | Should -Be 'ns1.contoso.com, ns2.contoso.com'
        $script:Alerts[0].Message | Should -Be 'contoso.com: Name servers changed from [ns1.oldhost.net, ns2.oldhost.net] to [ns1.contoso.com, ns2.contoso.com]'
        # Without -Append the next run, which sees no change, would resolve the finding before anyone read it
        Should -Invoke Write-AlertTrace -Times 1 -Exactly -ParameterFilter { $Append }
        $script:Saved[0].NSRecords | Should -Be 'ns1.contoso.com, ns2.contoso.com'
    }

    It 'treats a different order, letter case or trailing dot as unchanged' {
        $script:Stored = @([pscustomobject]@{ RowKey = 'contoso.com'; NSRecords = 'ns1.contoso.com, ns2.contoso.com' })
        $script:DomainData = @([pscustomobject]@{ Domain = 'contoso.com'; NSRecords = @('ns2.contoso.com', 'NS1.CONTOSO.COM.') })

        Get-CIPPAlertNSRecordChanged -TenantFilter 'tenant.onmicrosoft.com'

        Should -Invoke Write-AlertTrace -Times 1 -Exactly
        $script:Alerts | Should -BeNullOrEmpty
        Should -Invoke Add-CIPPAzDataTableEntity -Times 0 -Exactly
    }

    It 'keeps the baseline and stays quiet when a domain returns no name servers (<Name>)' -ForEach @(
        @{ Name = 'empty list'; Records = @() }
        @{ Name = 'missing'; Records = $null }
        @{ Name = 'blank'; Records = '' }
    ) {
        $script:Stored = @([pscustomobject]@{ RowKey = 'contoso.com'; NSRecords = 'ns1.contoso.com, ns2.contoso.com' })
        $script:DomainData = @([pscustomobject]@{ Domain = 'contoso.com'; NSRecords = $Records })

        Get-CIPPAlertNSRecordChanged -TenantFilter 'tenant.onmicrosoft.com'

        $script:Alerts | Should -BeNullOrEmpty
        Should -Invoke Add-CIPPAzDataTableEntity -Times 0 -Exactly
    }

    It 'only reports the domain that changed' {
        $script:Stored = @(
            [pscustomobject]@{ RowKey = 'contoso.com'; NSRecords = 'ns1.contoso.com, ns2.contoso.com' }
            [pscustomobject]@{ RowKey = 'fabrikam.com'; NSRecords = 'ns1.fabrikam.com' }
        )
        $script:DomainData = @(
            [pscustomobject]@{ Domain = 'contoso.com'; NSRecords = @('ns1.contoso.com.', 'ns2.contoso.com.') }
            [pscustomobject]@{ Domain = 'fabrikam.com'; NSRecords = @('ns1.evil.example.') }
        )

        Get-CIPPAlertNSRecordChanged -TenantFilter 'tenant.onmicrosoft.com'

        @($script:Alerts.Domain) | Should -Be @('fabrikam.com')
        @($script:Saved.RowKey) | Should -Be @('fabrikam.com')
    }

    It 'saves every changed domain in one write and ignores a repeated name server' {
        $script:DomainData = @(
            [pscustomobject]@{ Domain = 'contoso.com'; NSRecords = @('ns1.contoso.com.', 'NS1.contoso.com', 'ns2.contoso.com.') }
            [pscustomobject]@{ Domain = 'fabrikam.com'; NSRecords = 'ns1.fabrikam.com.' }
        )

        Get-CIPPAlertNSRecordChanged -TenantFilter 'tenant.onmicrosoft.com'

        Should -Invoke Add-CIPPAzDataTableEntity -Times 1 -Exactly
        @($script:Saved.NSRecords) | Should -Be @('ns1.contoso.com, ns2.contoso.com', 'ns1.fabrikam.com')
    }

    It 'leaves the baseline alone when the alert could not be recorded' {
        $script:Stored = @([pscustomobject]@{ RowKey = 'contoso.com'; NSRecords = 'ns1.oldhost.net' })
        Mock Write-AlertTrace { throw 'alert table unavailable' }

        Get-CIPPAlertNSRecordChanged -TenantFilter 'tenant.onmicrosoft.com'

        Should -Invoke Add-CIPPAzDataTableEntity -Times 0 -Exactly
        Should -Invoke Write-LogMessage -Times 1 -Exactly -ParameterFilter { $sev -eq 'Error' }
    }

    It 'does not report when there are no analyser results yet' {
        Mock Get-CIPPDomainAnalyser { }
        Get-CIPPAlertNSRecordChanged -TenantFilter 'tenant.onmicrosoft.com'
        Should -Invoke Write-AlertTrace -Times 0 -Exactly
        Should -Invoke Add-CIPPAzDataTableEntity -Times 0 -Exactly
    }

    It 'does not report or move the baseline when the stored name servers cannot be read (<Name>)' -ForEach @(
        @{ Name = 'terminating error'; Fail = { throw 'table unavailable' } }
        # The real table reader reports a failed read with Write-Error, which only stops under -ErrorAction Stop
        @{ Name = 'non-terminating error'; Fail = { Write-Error 'table unavailable' } }
    ) {
        Mock Get-CIPPAzDataTableEntity $Fail
        Get-CIPPAlertNSRecordChanged -TenantFilter 'tenant.onmicrosoft.com'
        Should -Invoke Write-AlertTrace -Times 0 -Exactly
        Should -Invoke Add-CIPPAzDataTableEntity -Times 0 -Exactly
        Should -Invoke Write-LogMessage -Times 1 -Exactly -ParameterFilter { $sev -eq 'Error' }
    }
}
