# The setup wizard posts the notification form as it is, so severity arrives as the picked options.

BeforeAll {
    $RepoRoot = Split-Path -Parent (Split-Path -Parent (Split-Path -Parent $PSCommandPath))

    class HttpResponseContext {
        [object]$StatusCode
        [object]$Body
    }
    $Accelerators = [psobject].Assembly.GetType('System.Management.Automation.TypeAccelerators')
    if (-not $Accelerators::Get.ContainsKey('HttpStatusCode')) {
        $Accelerators::Add('HttpStatusCode', [System.Net.HttpStatusCode])
    }

    function Test-CIPPAccess { param($Request, [switch]$TenantList) 'AllTenants' }
    function Get-CIPPAuthentication { }
    function Write-LogMessage { }
    function Assert-CIPPWebhookDestination { }
    function Get-CIPPTable { @{} }
    function Get-CIPPAzDataTableEntity { }
    function Add-CIPPAzDataTableEntity { param($Entity, [switch]$Force) $script:Saved = $Entity }

    . (Join-Path $RepoRoot 'Modules/CIPPCore/Public/Set-CIPPNotificationConfig.ps1')
    . (Get-ChildItem -Path (Join-Path $RepoRoot 'Modules/CIPPHTTP') -Recurse -Filter 'Invoke-ExecCombinedSetup.ps1' -File).FullName
}

Describe 'Invoke-ExecCombinedSetup notifications' {
    It 'saves the severities chosen in the setup wizard' {
        $Body = @{
            selectedOption = 'FirstSetup'
            email          = 'alerts@example.com'
            Severity       = @(@{ label = 'Error'; value = 'Error' }, @{ label = 'Critical'; value = 'Critical' })
        } | ConvertTo-Json -Depth 5 | ConvertFrom-Json
        $Request = [pscustomobject]@{ Params = @{ CIPPEndpoint = 'ExecCombinedSetup' }; Headers = @{}; Body = $Body }

        $Response = Invoke-ExecCombinedSetup -Request $Request

        $Response.Body | Should -Contain 'Successfully set the configuration'
        $script:Saved.email | Should -Be 'alerts@example.com'
        $script:Saved.Severity | Should -Be 'Error,Critical'
    }
}
