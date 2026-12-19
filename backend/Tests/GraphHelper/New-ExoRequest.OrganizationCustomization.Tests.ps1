# Pester tests for New-ExoRequest turning on organization customization when Exchange asks for it.

BeforeAll {
    $RepoRoot = Split-Path -Parent (Split-Path -Parent (Split-Path -Parent $PSCommandPath))
    $FunctionPath = Join-Path $RepoRoot 'Modules/CIPPCore/Public/GraphHelper/New-ExoRequest.ps1'

    function Get-AuthorisedRequest { param($TenantID) $true }
    function Get-GraphToken { param($Tenantid, $scope, [switch]$AsApp, [switch]$UseCertificate) @{ Authorization = 'Bearer t' } }
    function Get-Tenants { param([switch]$IncludeErrors, $TenantFilter) [pscustomobject]@{ customerId = 'tid'; defaultDomainName = 'contoso.example'; initialDomainName = 'contoso.onmicrosoft.com'; ComplianceUrl = 'https://eur.ps.compliance.protection.outlook.com' } }
    function Get-CIPPTextReplacement { param($TenantFilter, $Text, [switch]$EscapeForJson) $Text }
    function Invoke-CIPPRestMethod { param($Uri, $Method, $Body, $Headers, $ContentType, $ResponseHeadersVariable, $MaximumRedirection, [switch]$SkipHttpErrorCheck, $StatusCodeVariable, $TimeoutSec) }
    function Write-LogMessage { param($API, $tenant, $message, $Sev, $LogData, $headers) }
    function Get-CippException { param($Exception) @{ NormalizedError = "$Exception" } }
    function Write-Information { param($MessageData) }

    . $FunctionPath

    function New-HttpError {
        param([string]$Message)
        $Record = [System.Management.Automation.ErrorRecord]::new([System.Exception]::new('Response status code does not indicate success: 400'), 'Http400', 'InvalidOperation', $null)
        $Record.ErrorDetails = [System.Management.Automation.ErrorDetails]::new((ConvertTo-Json -Compress -Depth 5 -InputObject @{ error = @{ details = @{ message = $Message } } }))
        return $Record
    }

    $script:Dehydrated = "|Microsoft.Exchange.Management.Tasks.ValidationException|The command you tried to run isn't currently allowed in your organization. To run this command, you first need to run the command: Enable-OrganizationCustomization."
}

Describe 'New-ExoRequest organization customization' {
    It 'runs Enable-OrganizationCustomization once, does not retry the write, and still throws' {
        Mock Invoke-CIPPRestMethod { [pscustomobject]@{ value = @() } } -ParameterFilter { $Body -match '"CmdletName":"Enable-OrganizationCustomization"' }
        Mock Invoke-CIPPRestMethod { throw (New-HttpError $script:Dehydrated) }

        { New-ExoRequest -tenantid 'contoso.example' -cmdlet 'New-SafeLinksPolicy' -cmdParams @{ Name = 'x' } } | Should -Throw '*turned on organization customization*'

        Should -Invoke Invoke-CIPPRestMethod -Times 1 -Exactly -ParameterFilter { $Body -match '"CmdletName":"Enable-OrganizationCustomization"' }
        Should -Invoke Invoke-CIPPRestMethod -Times 1 -Exactly -ParameterFilter { $Body -match '"CmdletName":"New-SafeLinksPolicy"' }
    }

    It 'throws the original error when Enable-OrganizationCustomization itself fails, without looping' {
        Mock Invoke-CIPPRestMethod { throw (New-HttpError $script:Dehydrated) }

        { New-ExoRequest -tenantid 'contoso.example' -cmdlet 'New-SafeLinksPolicy' -cmdParams @{ Name = 'x' } } | Should -Throw $script:Dehydrated

        Should -Invoke Invoke-CIPPRestMethod -Times 2 -Exactly
    }

    It 'leaves Purview requests and unrelated errors alone' {
        Mock Invoke-CIPPRestMethod { throw (New-HttpError $script:Dehydrated) }
        { New-ExoRequest -tenantid 'contoso.example' -cmdlet 'New-DlpCompliancePolicy' -Compliance } | Should -Throw $script:Dehydrated
        Should -Invoke Invoke-CIPPRestMethod -Times 1 -Exactly

        Mock Invoke-CIPPRestMethod { throw (New-HttpError 'Policy already exists') }
        { New-ExoRequest -tenantid 'contoso.example' -cmdlet 'New-SafeLinksPolicy' } | Should -Throw 'Policy already exists'
        Should -Invoke Invoke-CIPPRestMethod -Times 2 -Exactly
    }
}
