BeforeAll {
    $RepoRoot = Split-Path -Parent (Split-Path -Parent (Split-Path -Parent $PSCommandPath))

    function Get-AuthorisedRequest { param($TenantID) $true }
    function Get-GraphToken { param($Tenantid, $scope, [switch]$AsApp, [switch]$UseCertificate) $script:Token = @{ Scope = $scope; AsApp = $AsApp.IsPresent }; @{ Authorization = 'Bearer t' } }
    function Get-Tenants { param([switch]$IncludeErrors, $TenantFilter) [pscustomobject]@{ customerId = 'tid'; defaultDomainName = 'contoso.example'; initialDomainName = 'contoso.onmicrosoft.com'; ComplianceUrl = 'https://nam12b.ps.compliance.protection.outlook.com' } }
    function Get-CIPPTextReplacement { param($TenantFilter, $Text, [switch]$EscapeForJson) $Text }
    function Write-Information { param($MessageData) }
    function Invoke-CIPPRestMethod {
        param($Uri, $Method, $Body, $Headers, $ContentType, $ResponseHeadersVariable)
        $script:Posted = $Uri
        [pscustomobject]@{ value = @() }
    }

    . (Join-Path $RepoRoot 'Modules/CIPPCore/Public/GraphHelper/New-ExoRequest.ps1')
    $script:Additional = Get-Content (Join-Path $RepoRoot 'Config/AdditionalPermissions.json') -Raw | ConvertFrom-Json
}

Describe 'New-ExoRequest token for a Purview simulation' {
    It 'starts a simulation with the delegated token Purview needs, at the same regional address, given <Case>' -ForEach @(
        @{ Case = 'a hashtable'; Params = @{ Identity = 'x'; StartSimulation = $true } }
        @{ Case = 'an ordered dictionary'; Params = [ordered]@{ Identity = 'x'; StartSimulation = $true } }
        @{ Case = 'a mode change with it'; Params = @{ Identity = 'x'; Mode = 'TestWithoutNotifications'; StartSimulation = $true } }
    ) {
        $null = New-ExoRequest -tenantid 'contoso.example' -cmdlet 'Set-AutoSensitivityLabelPolicy' -cmdParams $Params -Compliance -AsApp
        $script:Token.Scope | Should -Be 'https://dataservice.o365filtering.com/.default'
        $script:Token.AsApp | Should -BeFalse
        $script:Posted | Should -Be 'https://nam12b.ps.compliance.protection.outlook.com/adminapi/beta/tid/InvokeCommand'
    }

    It 'keeps the token of <Cmdlet> (<Case>)' -ForEach @(
        @{ Cmdlet = 'Set-AutoSensitivityLabelPolicy'; Case = 'a mode change'; Params = @{ Identity = 'x'; Mode = 'Enable' }; Compliance = $true; Scope = 'https://ps.compliance.protection.outlook.com/.default' }
        @{ Cmdlet = 'Get-AutoSensitivityLabelPolicy'; Case = 'no parameters'; Params = $null; Compliance = $true; Scope = 'https://ps.compliance.protection.outlook.com/.default' }
        @{ Cmdlet = 'New-DlpCompliancePolicy'; Case = 'another Purview write'; Params = @{ Name = 'x' }; Compliance = $true; Scope = 'https://ps.compliance.protection.outlook.com/.default' }
        @{ Cmdlet = 'Get-Mailbox'; Case = 'Exchange'; Params = @{ Identity = 'x' }; Compliance = $false; Scope = 'https://outlook.office365.com/.default' }
    ) {
        $null = New-ExoRequest -tenantid 'contoso.example' -cmdlet $Cmdlet -cmdParams $Params -Compliance:$Compliance -AsApp
        $script:Token.Scope | Should -Be $Scope
        $script:Token.AsApp | Should -BeTrue
    }

    It 'asks every tenant for the permission behind that token' {
        $Entry = @(foreach ($Resource in $script:Additional) { if ($Resource.resourceAppId -eq '00000007-0000-0ff1-ce00-000000000000') { $Resource } })
        $Entry.Count | Should -Be 1
        @($Entry[0].resourceAccess.id) | Should -Be @('AdminApi.AccessAsUser.All')
        @($Entry[0].resourceAccess.type) | Should -Be @('Scope')
    }
}
