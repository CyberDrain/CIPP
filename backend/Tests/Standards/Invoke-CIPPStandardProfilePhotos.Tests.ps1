BeforeAll {
    $RepoRoot = Split-Path -Parent (Split-Path -Parent (Split-Path -Parent $PSCommandPath))
    function Test-CIPPStandardLicense { [CmdletBinding()] param($StandardName, $TenantFilter, $Preset) $true }
    function New-GraphGetRequest { [CmdletBinding()] param($uri, $tenantid, $AsApp) }
    function New-GraphPostRequest { [CmdletBinding()] param($uri, $tenantid, $type, $body, $AsApp, $ContentType, $AddedHeaders) }
    function New-ExoRequest { [CmdletBinding()] param($tenantid, $cmdlet, $cmdParams, $Select, $useSystemMailbox, [switch]$Compliance) }
    function Set-CIPPStandardsCompareField { [CmdletBinding()] param($FieldName, $CurrentValue, $ExpectedValue, $TenantFilter) }
    function Write-StandardsAlert { [CmdletBinding()] param($object, $tenant, $standardName, $standardId, $message) }
    function Write-LogMessage { [CmdletBinding()] param($API, $tenant, $message, $sev, $LogData) }
    function Get-NormalizedError { [CmdletBinding()] param($Message) $Message }
    function Get-CippException { [CmdletBinding()] param($Exception) @{ NormalizedError = $Exception.Exception.Message } }
    . (Join-Path $RepoRoot 'Modules/CIPPStandards/Public/Standards/Invoke-CIPPStandardProfilePhotos.ps1')
    $script:Tenant = 'contoso.onmicrosoft.com'
}

Describe 'Invoke-CIPPStandardProfilePhotos report' {
    BeforeEach {
        Mock Set-CIPPStandardsCompareField { $script:Current = $CurrentValue | ConvertTo-Json -Compress -Depth 5; $script:Expected = $ExpectedValue | ConvertTo-Json -Compress -Depth 5 }
        Mock Write-StandardsAlert { }
        Mock Write-LogMessage { }
    }

    It '<State> with Graph roles [<Roles>] and Outlook web photo editing <Owa> is compliant: <Compliant>' -ForEach @(
        @{ State = 'enabled'; Roles = @(); Owa = $true; Compliant = $true }
        @{ State = 'enabled'; Roles = @(); Owa = $false; Compliant = $false }
        @{ State = 'disabled'; Roles = @('62e90394-69f5-4237-9190-012177145e10', 'fe930be7-5e62-47db-91af-98c3a49a38b1'); Owa = $false; Compliant = $true }
        @{ State = 'disabled'; Roles = @('62e90394-69f5-4237-9190-012177145e10', 'fe930be7-5e62-47db-91af-98c3a49a38b1'); Owa = $true; Compliant = $false }
        @{ State = 'disabled'; Roles = @('62e90394-69f5-4237-9190-012177145e10'); Owa = $false; Compliant = $false }
    ) {
        Mock New-GraphGetRequest { [pscustomobject]@{ allowedRoles = $Roles } }
        Mock New-ExoRequest { [pscustomobject]@{ Identity = 'OwaMailboxPolicy-Default'; SetPhotoEnabled = $Owa } }
        Invoke-CIPPStandardProfilePhotos -Tenant $script:Tenant -Settings ([pscustomobject]@{ state = $State; remediate = $false; alert = $true; report = $true })
        ($script:Current -eq $script:Expected) | Should -Be $Compliant -Because "$script:Current vs $script:Expected"
        Should -Invoke Write-StandardsAlert -Times ([int](-not $Compliant)) -Exactly
    }
}
