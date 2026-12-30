# The warmup API-client check must expect exactly the audiences Set-CippApiAuth ("Save to Azure") writes,
# or it rewrites authsettingsV2 on every container start.

BeforeAll {
    $RepoRoot = Split-Path -Parent (Split-Path -Parent (Split-Path -Parent $PSCommandPath))
    $Auth = Join-Path $RepoRoot 'Modules/CIPPCore/Public/Authentication'
    . (Join-Path $Auth 'Initialize-CIPPAuth.ps1')
    . (Join-Path $Auth 'Set-CippApiAuth.ps1')
    . (Join-Path $Auth 'Get-CippMcpKnownClients.ps1')

    if (-not ('Craft.Services.AppLifecycleBridge' -as [type])) {
        Add-Type -TypeDefinition @'
namespace Craft.Services {
  public static class AppLifecycleBridge {
    public static bool IsEasyAuthConfigured() { return true; }
    public static bool ReconcileAuthPolicy(string reason) { return false; }
    public static void RequestSetupMode(string reason) { }
  }
}
'@
    }

    $script:TenantId = '11111111-1111-1111-1111-111111111111'
    $script:SsoAppId = '22222222-2222-2222-2222-222222222222'
    $script:SamAppId = '33333333-3333-3333-3333-333333333333'
    $script:McpClientId = '44444444-4444-4444-4444-444444444444'
    $script:McpResourceId = '55555555-5555-5555-5555-555555555555'
    $script:HostName = 'cippabc12.azurewebsites.net'

    $script:SavedEnv = @{}
    $script:EnvValues = @{
        CIPPNG                               = 'true'
        WEBSITE_HOSTNAME                     = $script:HostName
        WEBSITE_SITE_NAME                    = 'cippabc12'
        WEBSITE_RESOURCE_GROUP               = 'cipp-rg'
        WEBSITE_OWNER_NAME                   = '99999999-9999-9999-9999-999999999999+cipp-rg-AustraliaEastwebspace-Linux'
        WEBSITE_DEPLOYMENT_ID                = 'cippabc12'
        AzureWebJobsStorage                  = 'DefaultEndpointsProtocol=https;AccountName=x;AccountKey=eA==;EndpointSuffix=core.windows.net'
        WEBSITE_AUTH_PRM_DEFAULT_WITH_SCOPES = "https://$($script:HostName)/user_impersonation offline_access openid profile"
        CRAFT_PRM                            = (@{ scopes_supported = @("https://$($script:HostName)/user_impersonation", 'offline_access') } | ConvertTo-Json -Compress)
        NonLocalHostAzurite                  = $null
        CIPP_SSO_MIGRATION_APPID             = $null
        CIPP_SSO_RESET                       = $null
        WEBSITE_AUTH_V2_CONFIG_JSON          = $null
        ApplicationID                        = $null
        TenantID                             = $null
    }
    $script:EnvValues.CRAFT_PRM_AS = $script:EnvValues.CRAFT_PRM
    foreach ($Name in $script:EnvValues.Keys) {
        $script:SavedEnv[$Name] = [System.Environment]::GetEnvironmentVariable($Name)
        [System.Environment]::SetEnvironmentVariable($Name, $script:EnvValues[$Name])
    }

    function New-AuthConfig([string[]]$Audiences) {
        @{
            platform          = @{ enabled = $true }
            globalValidation  = @{ requireAuthentication = $true; unauthenticatedClientAction = 'RedirectToLoginPage' }
            identityProviders = @{
                azureActiveDirectory = @{
                    enabled      = $true
                    registration = @{ clientId = $script:SsoAppId; clientSecretSettingName = 'AUTH_SECRET'; openIdIssuer = "https://login.microsoftonline.com/$($script:TenantId)/v2.0" }
                    validation   = @{
                        allowedAudiences           = $Audiences
                        defaultAuthorizationPolicy = @{ allowedApplications = @($script:SsoAppId, $script:McpClientId) }
                    }
                }
            }
        } | ConvertTo-Json -Depth 10 -Compress
    }

    function Get-CippKeyVaultName { 'cippabc12' }
    function Get-CIPPAuthentication { $env:ApplicationID = $script:SamAppId; $env:TenantID = $script:TenantId; $true }
    function Update-CIPPSAMRedirectUri { }
    function Update-CIPPSSORedirectUri { }
    function Update-CIPPSSOPreconsent { }
    function Get-CippKeyVaultSecret { param($VaultName, $Name, [switch]$AsPlainText) if ($Name -eq 'SSOMultiTenant') { 'False' } }
    function Get-CippTable { param($tablename) @{ TableName = $tablename } }
    function Get-CIPPAzDataTableEntity {
        param($TableName, $Filter)
        switch ($TableName) {
            'ApiClients' { [PSCustomObject]@{ PartitionKey = 'ApiClients'; RowKey = $script:McpClientId; Enabled = $true; MCPAllowed = 'True' } }
            'CippMcpResource' { [PSCustomObject]@{ PartitionKey = 'McpResource'; RowKey = 'McpResource'; AppId = $script:McpResourceId; ObjectId = '66666666-6666-6666-6666-666666666666'; ScopeId = '77777777-7777-7777-7777-777777777777' } }
        }
    }
    function Get-CippProtectedAppId { @($script:SsoAppId, $script:SamAppId) }
    function Grant-CippAppGraphConsent { @{ Action = 'nochange' } }
    function Set-CippMcpResourcePreAuth { $false }
    function New-GraphGetRequest { param($uri) if ($uri -match $script:McpResourceId) { @{ appId = $script:McpResourceId } } }
    function Request-CIPPRestart { param($Reason) }
    function Get-CIPPFunctionAppResourceGroup { 'cipp-rg' }
    function Get-CippMcpScopeAppSettings { @{} }
    function Update-CIPPAzFunctionAppSetting { }
    function New-CIPPAzRestRequest { param($Uri, $Method, $Body, $ContentType) @{ id = 'x' } }
}

AfterAll {
    foreach ($Name in $script:SavedEnv.Keys) { [System.Environment]::SetEnvironmentVariable($Name, $script:SavedEnv[$Name]) }
}

Describe 'Initialize-CIPPAuth API client check' {
    BeforeEach {
        Mock New-CIPPAzRestRequest { @{ id = 'x' } }
    }

    It 'leaves the config alone when it holds what Save to Azure writes' {
        $env:WEBSITE_AUTH_V2_CONFIG_JSON = New-AuthConfig @("api://$script:SsoAppId", "api://$script:McpClientId", "https://$script:HostName", "https://$script:HostName/api/ExecMcp", "api://$script:McpResourceId", $script:McpResourceId)
        $null = Initialize-CIPPAuth 6>$null
        Should -Invoke New-CIPPAzRestRequest -Times 0 -Exactly -ParameterFilter { $Uri -like '*authsettingsV2*' }
    }

    It 'rewrites the config when the MCP resource app audience is missing' {
        $env:WEBSITE_AUTH_V2_CONFIG_JSON = New-AuthConfig @("api://$script:SsoAppId", "api://$script:McpClientId", "https://$script:HostName", "https://$script:HostName/api/ExecMcp")
        $null = Initialize-CIPPAuth 6>$null
        Should -Invoke New-CIPPAzRestRequest -Times 1 -Exactly -ParameterFilter { $Uri -like '*authsettingsV2*' -and $Body -match "api://$script:McpResourceId" }
    }
}
