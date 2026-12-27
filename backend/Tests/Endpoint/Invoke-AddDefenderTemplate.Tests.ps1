# Pester tests for Invoke-AddDefenderTemplate. A settings catalog template deploys under the name inside
# its payload, so that name has to be the template's own, not the name of the policy the deployment form
# and the Defender baselines own in every tenant.

BeforeAll {
    $RepoRoot = Split-Path -Parent (Split-Path -Parent (Split-Path -Parent $PSCommandPath))
    . (Join-Path $RepoRoot 'Modules/CIPPHTTP/Public/Entrypoints/HTTP Functions/Endpoint/MEM/Invoke-AddDefenderTemplate.ps1')
    foreach ($Name in 'Set-CIPPDefenderAVPolicy', 'Set-CIPPDefenderASRPolicy', 'Set-CIPPDefenderEDRPolicy', 'Set-CIPPDefenderExclusionPolicy', 'Get-CIPPIntunePolicyName') {
        . (Join-Path $RepoRoot "Modules/CIPPCore/Public/$Name.ps1")
    }

    class HttpResponseContext { [object]$StatusCode; [object]$Body }
    $Accelerators = [psobject].Assembly.GetType('System.Management.Automation.TypeAccelerators')
    if (-not $Accelerators::Get.ContainsKey('HttpStatusCode')) {
        $Accelerators::Add('HttpStatusCode', [System.Net.HttpStatusCode])
    }

    function Get-CippTable { param($tablename) @{ TableName = $tablename } }
    function Add-CIPPAzDataTableEntity { param($TableName, $Entity, [switch]$Force) $script:Saved.Add(($Entity.JSON | ConvertFrom-Json)) }
    function Write-LogMessage { param($headers, $API, $tenant, $message, $Sev, $LogData) }
    function Get-CippException { param($Exception) @{ NormalizedError = "$Exception" } }
}

Describe 'Invoke-AddDefenderTemplate' {
    BeforeEach {
        $script:Saved = [System.Collections.Generic.List[object]]::new()
        $script:Response = Invoke-AddDefenderTemplate -Request ([pscustomobject]@{
                Params = @{ CIPPEndpoint = 'AddDefenderTemplate' }
                Body   = [pscustomobject]@{
                    templateName = 'Contoso LOB'
                    Policy       = [pscustomobject]@{ ScanArchives = $true }
                    ASR          = [pscustomobject]@{ BlockWin32Macro = $true; Mode = 'audit' }
                    EDR          = [pscustomobject]@{ SampleSharing = $true; Config = $true }
                    Exclusion    = [pscustomobject]@{ excludedPaths = @('C:\LOB') }
                }
            })
    }

    It 'saves a template that deploys under its own name: <_>' -ForEach 'AV Policy', 'ASR Policy', 'EDR Policy', 'AV Exclusion Policy' {
        $Name = "Contoso LOB - $_"
        $Template = $script:Saved.Where({ $_.Displayname -eq $Name }, 'First')[0]
        Get-CIPPIntunePolicyName -TemplateType $Template.Type -RawJSON $Template.RAWJson -DisplayName $Template.Displayname | Should -Be $Name
    }

    It 'leaves no default policy name in any template' {
        $script:Saved.Count | Should -Be 4
        ($script:Saved.RAWJson -join "`n") | Should -Not -Match '"Default AV|"ASR Default rules"|"EDR Configuration"'
    }

    It 'keeps the settings of each section' {
        foreach ($Template in $script:Saved) { @(($Template.RAWJson | ConvertFrom-Json).settings).Count | Should -BeGreaterThan 0 }
        ($script:Saved.RAWJson -join "`n") | Should -Match 'C:\\\\LOB'
    }
}
