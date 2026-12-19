# Pester tests for Invoke-AddSensitivityLabelPolicy: deploying a label policy template to the selected tenants

BeforeAll {
    $RepoRoot = Split-Path -Parent (Split-Path -Parent (Split-Path -Parent $PSCommandPath))
    $script:Fixture = Get-Content (Join-Path $RepoRoot 'Tests/Security/Fixtures/SensitivityLabelReads.json') -Raw

    ([PSObject].Assembly.GetType('System.Management.Automation.TypeAccelerators')).GetMethod('Add').Invoke(
        $null, @('HttpStatusCode', [System.Net.HttpStatusCode]))
    class HttpResponseContext {
        [int]$StatusCode
        [object]$Body
    }

    $script:Logs = [System.Collections.Generic.List[object]]::new()
    $script:Calls = [System.Collections.Generic.List[object]]::new()
    function Write-LogMessage { param($headers, $API, $tenant, $message, $Sev, $LogData) $script:Logs.Add([pscustomobject]@{ Sev = $Sev; tenant = $tenant; message = $message }) }
    function Get-CippException { param($Exception) [pscustomobject]@{ NormalizedError = "$($Exception.Exception.Message)" } }
    function Test-CIPPAccess { param($Request, [switch]$TenantList) $script:AllowedIds }
    function Get-Tenants { param([switch]$IncludeErrors) $script:Tenants }
    function New-ExoRequest {
        [CmdletBinding()]
        param($tenantid, $cmdlet, $cmdParams, [switch]$Compliance, $useSystemMailbox, [switch]$SkipTextReplacement)
        $script:Calls.Add([pscustomobject]@{ tenantid = $tenantid; cmdlet = $cmdlet; cmdParams = $cmdParams })
        if ($cmdlet -eq 'Get-Label') { return $script:Reads[$tenantid].Labels }
        if ($cmdlet -eq 'Get-LabelPolicy') {
            if ($script:ReadFails -contains $tenantid) { Write-Error 'Failed to get the Compliance URL, invalid URL - check the Anchor and try again.'; return }
            return $script:Reads[$tenantid].Policies
        }
        if ($script:WriteFails -contains $tenantid) { Write-Error "|Microsoft.Exchange.Management.UnifiedPolicy.DefaultMipLabelNotFoundException|Default MIP label 'be12e636-a2c6-4691-ad89-937d523808ab' is not found in published labels."; return }
    }
    foreach ($File in 'Compare-CIPPSensitivityLabelPolicy', 'Set-CIPPSensitivityLabelPolicy', 'ConvertTo-CIPPExoHashtable', 'Get-CippBulkStatusCode', 'Get-CippErrorStatusCode') {
        . (Join-Path $RepoRoot "Modules/CIPPCore/Public/$File.ps1")
    }
    . (Join-Path $RepoRoot 'Modules/CIPPHTTP/Public/Entrypoints/HTTP Functions/Security/Compliance-SensitivityLabel/Invoke-AddSensitivityLabelPolicy.ps1')

    $script:Contoso = [pscustomobject]@{ defaultDomainName = 'contoso.onmicrosoft.com'; customerId = '11111111-1111-1111-1111-111111111111' }
    $script:Fabrikam = [pscustomobject]@{ defaultDomainName = 'fabrikam.onmicrosoft.com'; customerId = '22222222-2222-2222-2222-222222222222' }
    $script:Probe = '{"Name":"CIPPLp Probe","Labels":[{"DisplayName":"CIPPLp B"},{"DisplayName":"CIPPLp Child","ParentDisplayName":"CIPPLp Group"},{"DisplayName":"CIPPLp A"}],"AdvancedSettings":{"outlookdefaultlabel":"None","defaultlabelid":{"DisplayName":"CIPPLp B"}}}'
    $script:Copy = '{"Name":"CIPPLp Copy","Labels":[{"DisplayName":"CIPPLp A"}],"ExchangeLocation":["All"],"AdvancedSettings":{"mandatory":"true"},"GUID":"7c1e9d55-6f0c-4f7a-9a59-0d7bfe2c7a11"}'

    function Invoke-Deploy($Tenants, $Json = $script:Probe) {
        Invoke-AddSensitivityLabelPolicy -Request ([pscustomobject]@{
                Params  = @{ CIPPEndpoint = 'AddSensitivityLabelPolicy' }
                Headers = @{}
                Query   = [pscustomobject]@{}
                Body    = [pscustomobject]@{
                    PowerShellCommand = $Json
                    selectedTenants   = @(foreach ($Tenant in $Tenants) { [pscustomobject]@{ label = $Tenant; value = $Tenant } })
                }
            }) -TriggerMetadata $null
    }
    function Get-WriteCall { @($script:Calls).Where({ $_.cmdlet -notlike 'Get-*' }) }
}

Describe 'Invoke-AddSensitivityLabelPolicy' {
    BeforeEach {
        $script:Reads = @{}
        foreach ($Tenant in 'contoso.onmicrosoft.com', 'fabrikam.onmicrosoft.com') { $script:Reads[$Tenant] = $script:Fixture | ConvertFrom-Json }
        $script:Tenants = @($script:Contoso, $script:Fabrikam)
        $script:AllowedIds = @('AllTenants')
        $script:ReadFails = @()
        $script:WriteFails = @()
        $script:Calls.Clear()
        $script:Logs.Clear()
    }

    Context 'refused requests' {
        It 'answers 400 without reading any tenant when <Case>' -ForEach @(
            @{ Case = 'there is no template'; Json = ''; Tenants = @('contoso.onmicrosoft.com'); Message = 'PowerShellCommand must be the label policy template as JSON.' }
            @{ Case = 'the template is not JSON'; Json = '{"Name":'; Tenants = @('contoso.onmicrosoft.com'); Message = 'PowerShellCommand is not valid JSON.' }
            @{ Case = 'the template cannot be deployed'; Json = '{"Name":"P","Labels":[{"DisplayName":"CIPPLp A"}],"ExchangeLocationException":["Demo User"]}'; Tenants = @('contoso.onmicrosoft.com'); Message = "Nothing was written: the template holds 'ExchangeLocationException'*" }
            @{ Case = 'no tenant is selected'; Json = '{"Name":"CIPPLp Probe","Labels":[{"DisplayName":"CIPPLp B"}]}'; Tenants = @(); Message = 'Select at least one tenant.' }
            @{ Case = 'All Tenants is selected'; Json = '{"Name":"CIPPLp Probe","Labels":[{"DisplayName":"CIPPLp B"}]}'; Tenants = @('contoso.onmicrosoft.com', 'AllTenants'); Message = 'All Tenants cannot be used*' }
        ) {
            $Response = Invoke-Deploy $Tenants $Json
            $Response.StatusCode | Should -Be 400
            $Response.Body.Results | Should -BeLike $Message
            $script:Calls.Count | Should -Be 0
            @($script:Logs.Sev) | Should -Be @('Warning')
            $script:Logs[0].tenant | Should -Be 'Global'
        }

        It 'answers 403 without reading any tenant when no selected tenant is one the role reaches' {
            $script:AllowedIds = @($script:Fabrikam.customerId)
            $Response = Invoke-Deploy @('contoso.onmicrosoft.com', 'unknown.onmicrosoft.com')
            $Response.StatusCode | Should -Be 403
            @($Response.Body.Results.resultText) | Should -Be @(
                'contoso.onmicrosoft.com is not a tenant your role can deploy to, so nothing was written.'
                'unknown.onmicrosoft.com is not a tenant your role can deploy to, so nothing was written.')
            $script:Calls.Count | Should -Be 0
        }

        It 'refuses the tenants outside the role, never touching them, and deploys to the rest with 207' {
            $script:AllowedIds = @($script:Fabrikam.customerId)
            $Response = Invoke-Deploy @('contoso.onmicrosoft.com', 'fabrikam.onmicrosoft.com')
            $Response.StatusCode | Should -Be 207
            @($Response.Body.Results.state) | Should -Be @('error', 'success')
            @($script:Calls.tenantid | Select-Object -Unique) | Should -Be @('fabrikam.onmicrosoft.com')
        }
    }

    Context 'per tenant' {
        It 'reads each tenant once, writes once, and passes the tenant on every Exchange call, for duplicates too' {
            $Response = Invoke-Deploy @('contoso.onmicrosoft.com', 'CONTOSO.onmicrosoft.com', $script:Contoso.customerId)
            $Response.StatusCode | Should -Be 200
            @($script:Calls.cmdlet) | Should -Be @('Get-Label', 'Get-LabelPolicy', 'Set-LabelPolicy')
            @($script:Calls.tenantid | Select-Object -Unique) | Should -Be @('contoso.onmicrosoft.com')
            (Get-WriteCall)[0].cmdParams.AddLabels | Should -Be @('CIPPLp A')
            @($Response.Body.Results.resultText) | Should -Be @("contoso.onmicrosoft.com: Updated label policy 'CIPPLp Probe': added labels CIPPLp A.")
            @($script:Logs.Sev) | Should -Be @('Info')
        }

        It 'answers 207 when one tenant is written and the other has a restricted policy, and writes nothing to that one' {
            ($script:Reads['fabrikam.onmicrosoft.com'].Policies | Where-Object Name -EQ 'Global sensitivity label policy').ExchangeLocationException = @('Demo User')
            $Json = '{"Name":"Global sensitivity label policy","Labels":[{"DisplayName":"CIPPLp A"}],"ExchangeLocation":["All"]}'
            $Response = Invoke-Deploy @('contoso.onmicrosoft.com', 'fabrikam.onmicrosoft.com') $Json
            $Response.StatusCode | Should -Be 207
            @($Response.Body.Results.state) | Should -Be @('success', 'error')
            $Response.Body.Results[1].resultText | Should -BeLike "fabrikam.onmicrosoft.com: Nothing was written: label policy 'Global sensitivity label policy' publishes to a restricted audience*"
            @((Get-WriteCall).tenantid) | Should -Be @('contoso.onmicrosoft.com')
            ($script:Logs | Where-Object tenant -EQ 'fabrikam.onmicrosoft.com').Sev | Should -Be 'Warning'
        }

        It 'answers 200 and writes nothing when every tenant already matches' {
            $Response = Invoke-Deploy @('contoso.onmicrosoft.com', 'fabrikam.onmicrosoft.com') '{"Name":"CIPPLp Probe","Labels":[{"DisplayName":"CIPPLp B"}]}'
            $Response.StatusCode | Should -Be 200
            Get-WriteCall | Should -BeNullOrEmpty
            $Response.Body.Results[0].resultText | Should -BeLike "contoso.onmicrosoft.com: Label policy 'CIPPLp Probe' already has everything the template sets; nothing was written.*"
            @($script:Logs.Sev) | Should -Be @('Info', 'Info')
        }

        It 'creates the policy and adds the mandatory labelling warning to the answer' {
            $Response = Invoke-Deploy @('contoso.onmicrosoft.com') $script:Copy
            $Response.StatusCode | Should -Be 200
            (Get-WriteCall)[0].cmdlet | Should -Be 'New-LabelPolicy'
            $Response.Body.Results[0].resultText | Should -Be "contoso.onmicrosoft.com: Created label policy 'CIPPLp Copy' for all users with labels CIPPLp A; users must label documents and emails. Users get the labels within 24 hours. Warning: Users must pick a label for every email: the policy has no default label for emails."
        }

        It 'answers 500 when every tenant fails: a read that fails is logged as an error' {
            $script:ReadFails = @('contoso.onmicrosoft.com')
            $Response = Invoke-Deploy @('contoso.onmicrosoft.com')
            $Response.StatusCode | Should -Be 500
            $Response.Body.Results[0].state | Should -Be 'error'
            $Response.Body.Results[0].resultText | Should -BeLike "Could not deploy label policy 'CIPPLp Probe' to contoso.onmicrosoft.com: *invalid URL*"
            Get-WriteCall | Should -BeNullOrEmpty
            @($script:Logs.Sev) | Should -Be @('Error')
        }

        It 'answers 500 with Microsoft''s refusal when the write fails, logged once' {
            $script:WriteFails = @('contoso.onmicrosoft.com')
            $Response = Invoke-Deploy @('contoso.onmicrosoft.com')
            $Response.StatusCode | Should -Be 500
            $Response.Body.Results[0].resultText | Should -BeLike "Could not write label policy 'CIPPLp Probe' in contoso.onmicrosoft.com: *is not found in published labels."
            @($script:Logs.Sev) | Should -Be @('Error')
        }

        It 'refuses a tenant missing a template label, naming it, with nothing written' {
            (($script:Reads['contoso.onmicrosoft.com'].Labels) | Where-Object DisplayName -EQ 'CIPPLp A').Mode = 'PendingDeletion'
            $Response = Invoke-Deploy @('contoso.onmicrosoft.com')
            $Response.StatusCode | Should -Be 500
            $Response.Body.Results[0].resultText | Should -Be "contoso.onmicrosoft.com: Nothing was written: labels 'CIPPLp A' do not exist yet or are being deleted. Deploy those labels first."
            Get-WriteCall | Should -BeNullOrEmpty
        }
    }
}
