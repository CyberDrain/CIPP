# The display-only fields the analyser stores beside the scored checks: SPF lookup count and the weakest DKIM key.
BeforeAll {
    $BackendRoot = Split-Path -Parent (Split-Path -Parent (Split-Path -Parent $PSCommandPath))
    . (Join-Path $BackendRoot 'Modules/CIPPActivityTriggers/Public/Entrypoints/Activity Triggers/Domain Analyser/Push-DomainAnalyserDomain.ps1')

    function Get-CippTable { param($tablename) @{ Name = $tablename } }
    function Get-CIPPAzDataTableEntity { param($Name, $Filter) }
    function Add-CIPPAzDataTableEntity { param($Name, $Entity, [switch]$Force) }
    function Set-DnsResolver { param($Resolver) }
    function Register-CIPPMailProviders { param([switch]$Force) }
    function Write-LogMessage { param($API, $tenant, $message, $LogData, $sev) }
    function Get-CippException { param($Exception) }
    function New-ExoRequest { }
    function Read-NSRecord { param($Domain) }
    function Read-MXRecord { param($Domain) }
    function Read-SpfRecord { param($Domain) }
    function Read-DmarcPolicy { param($Domain) }
    function Test-DNSSEC { param($Domain) }
    function Read-DkimRecord { param($Domain, $Selectors, [switch]$FallbackToMicrosoftSelectors) }
    function Resolve-DnsHttpsQuery { param($Domain, $RecordType) }
    function Read-AutoDiscoverRecord { param($Domain) }
    function Test-MtaSts { param($Domain) }

    function New-Dkim([int[]]$KeySizes, [string[]]$Fails = @()) {
        $Index = 0
        [pscustomobject]@{
            Records         = @(foreach ($Size in $KeySizes) { $Index++; [pscustomobject]@{ Selector = "selector$Index"; Record = 'v=DKIM1'; PublicKeyInfo = [pscustomobject]@{ KeySize = $Size } } })
            Selectors       = @('selector1')
            ValidationFails = $Fails
        }
    }
}

Describe 'Push-DomainAnalyserDomain display fields' {
    BeforeEach {
        $script:Saved = $null
        Mock Get-CIPPAzDataTableEntity {
            if ($Name -eq 'Config') { [pscustomobject]@{ Resolver = 'Google' } }
            else { [pscustomobject]@{ RowKey = 'contoso.com'; PartitionKey = 'TenantDomains'; TenantId = 'contoso.onmicrosoft.com'; TenantDetails = '{"Tenant":"contoso.onmicrosoft.com","TenantGUID":"g1"}' } }
        }
        Mock Add-CIPPAzDataTableEntity { if ($Name -eq 'Domains') { $script:Saved = $Entity } }
        Mock Set-DnsResolver { }
        Mock Register-CIPPMailProviders { }
        Mock Write-LogMessage { }
        Mock Get-CippException { }
        Mock New-ExoRequest { }
        Mock Read-NSRecord { [pscustomobject]@{ Records = @('ns1.contoso.com.') } }
        Mock Read-MXRecord { [pscustomobject]@{ Records = @('mx'); MailProvider = [pscustomobject]@{ Name = 'Microsoft 365' }; ValidationFails = @() } }
        Mock Read-SpfRecord { [pscustomobject]@{ Record = 'v=spf1 include:spf.protection.outlook.com -all'; RecordCount = 1; LookupCount = 7; ValidationFails = @() } }
        Mock Read-DmarcPolicy { [pscustomobject]@{ Record = 'v=DMARC1; p=reject'; Policy = 'reject'; SubdomainPolicy = 'reject'; Percent = 100; ReportingEmails = @('a@contoso.com'); ValidationFails = @() } }
        Mock Test-DNSSEC { [pscustomobject]@{ ValidationFails = @() } }
        Mock Read-DkimRecord { New-Dkim 2048 }
        Mock Resolve-DnsHttpsQuery { [pscustomobject]@{ Answer = @() } }
        Mock Read-AutoDiscoverRecord { [pscustomobject]@{ ValidationFails = @(); ValidationWarns = @() } }
        Mock Test-MtaSts { [pscustomobject]@{ StsRecord = [pscustomobject]@{ Record = 'v=STSv1; id=1'; IsValid = $true }; StsPolicy = [pscustomobject]@{ Mode = 'enforce'; IsValid = $true } } }
    }

    It 'stores the SPF lookup count and the DKIM key size as numbers in the saved result' {
        $Result = Push-DomainAnalyserDomain -Item @{ RowKey = 'contoso.com' }
        $Result.SPFLookupCount | Should -Be 7
        $Result.DKIMKeySize | Should -Be 2048
        $Result.Score | Should -Be $Result.MaximumScore
        $Result.ScoreExplanation.Check | Should -Not -Contain 'DKIM'
        $script:Saved.DomainAnalyser | Should -Match '"SPFLookupCount":7[,}]'
        $script:Saved.DomainAnalyser | Should -Match '"DKIMKeySize":2048[,}]'
    }

    It 'reports the weakest key and advises rotating it without taking points' {
        Mock Read-DkimRecord { New-Dkim 2048, 1024 }
        $Result = Push-DomainAnalyserDomain -Item @{ RowKey = 'contoso.com' }
        $Result.DKIMKeySize | Should -Be 1024
        $Result.DKIMEnabled | Should -BeTrue
        $Result.Score | Should -Be $Result.MaximumScore
        $Finding = @($Result.ScoreExplanation | Where-Object Check -EQ 'DKIM')
        $Finding | Should -HaveCount 1
        $Finding[0].Finding | Should -Be 'DKIM key is only 1024 bit. Rotate to a 2048 bit key'
        $Finding[0].Points | Should -Be 0
    }

    It 'keeps the key size but adds no rotation advice when DKIM itself fails' {
        Mock Read-DkimRecord { New-Dkim 512 -Fails 'selector1 - Key size is less than 1024 bit, found 512.' }
        $Result = Push-DomainAnalyserDomain -Item @{ RowKey = 'contoso.com' }
        $Result.DKIMKeySize | Should -Be 512
        $Result.DKIMEnabled | Should -BeFalse
        @($Result.ScoreExplanation | Where-Object Check -EQ 'DKIM').Finding | Should -Be @('DKIM Not Configured')
    }

    It 'leaves the key size empty when <Name>' -ForEach @(
        @{ Name = 'no DKIM record was found'; Dkim = { [pscustomobject]@{ Records = @(); Selectors = @(); ValidationFails = @('none found') } } }
        @{ Name = 'a record has no readable key'; Dkim = { [pscustomobject]@{ Records = @([pscustomobject]@{ Selector = 'selector1'; Record = 'v=DKIM1'; PublicKeyInfo = $null }); Selectors = @('selector1'); ValidationFails = @() } } }
        @{ Name = 'the DKIM lookup errors'; Dkim = { throw 'timeout' } }
    ) {
        Mock Read-DkimRecord $Dkim
        $Result = Push-DomainAnalyserDomain -Item @{ RowKey = 'contoso.com' }
        $Result.DKIMKeySize | Should -BeNullOrEmpty
        $script:Saved.DomainAnalyser | Should -Match '"DKIMKeySize":null'
        $Result.ScoreExplanation.Finding | Should -Not -Match 'Rotate'
    }

    It 'leaves the SPF lookup count empty when <Name>' -ForEach @(
        @{ Name = 'there is no SPF record'; Spf = { [pscustomobject]@{ Record = ''; RecordCount = 0; LookupCount = 0; ValidationFails = @('No SPF record') } } }
        @{ Name = 'the SPF lookup errors'; Spf = { throw 'timeout' } }
    ) {
        Mock Read-SpfRecord $Spf
        $Result = Push-DomainAnalyserDomain -Item @{ RowKey = 'contoso.com' }
        $Result.SPFLookupCount | Should -BeNullOrEmpty
        $script:Saved.DomainAnalyser | Should -Match '"SPFLookupCount":null'
    }
}
