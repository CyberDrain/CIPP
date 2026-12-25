BeforeAll {
    $RepoRoot = Split-Path -Parent (Split-Path -Parent (Split-Path -Parent $PSCommandPath))
    function New-GraphGETRequest { param($Uri, $tenantid) }
    function New-GraphPOSTRequest { param($uri, $tenantid, $type, $body) }
    function Get-CippTable { param($tablename) @{} }
    function Get-CIPPAzDataTableEntity { param($Filter) }
    function Compare-CIPPIntuneObject { param($ReferenceObject, $DifferenceObject, $compareType) }
    function Write-LogMessage { param($API, $headers, $tenant, $message, $sev) }
    function Get-CippException { param($Exception) @{ NormalizedError = $Exception.Exception.Message } }
    . (Join-Path $RepoRoot 'Modules/CIPPCore/Public/Sync-CIPPReusablePolicySettings.ps1')

    $script:TemplateInfo = [pscustomobject]@{
        RawJSON          = '{"ref":"src-1"}'
        ReusableSettings = @([pscustomobject]@{ templateId = 'tpl-1'; sourceId = 'src-1'; displayName = 'Shared setting' })
    }
}

Describe 'Sync-CIPPReusablePolicySettings' {
    BeforeEach {
        Mock Get-CIPPAzDataTableEntity { [pscustomobject]@{ RowKey = 'tpl-1'; JSON = (@{ RawJSON = '{"displayName":"Shared setting","settingInstance":{"settingDefinitionId":"def-1"}}' } | ConvertTo-Json) } }
        Mock Compare-CIPPIntuneObject { 'different' }
        Mock New-GraphPOSTRequest { [pscustomobject]@{ id = 'created-id' } }
        Mock Write-LogMessage { }
    }

    It 'updates a setting that differs and records it' {
        Mock New-GraphPOSTRequest { }
        Mock New-GraphGETRequest { [pscustomobject]@{ id = 'tenant-id'; displayName = 'Shared setting' } }
        $Result = Sync-CIPPReusablePolicySettings -TemplateInfo $script:TemplateInfo -Tenant 'contoso.onmicrosoft.com' -Headers @{ user = 'tech' } -APIName 'AddPolicy'
        Should -Invoke New-GraphPOSTRequest -Times 1 -Exactly -ParameterFilter { $type -eq 'PUT' -and $uri -like '*/tenant-id' }
        Should -Invoke Write-LogMessage -Times 1 -Exactly -ParameterFilter { $sev -eq 'Info' -and $API -eq 'AddPolicy' -and $headers.user -eq 'tech' -and $message -like 'Updated existing reusable setting*' }
        $Result.RawJSON | Should -Be '{"ref":"tenant-id"}'
    }

    It 'uses the first of several settings with the same name and warns about it' {
        Mock New-GraphPOSTRequest { }
        Mock New-GraphGETRequest { 'first-id', 'second-id' | ForEach-Object { [pscustomobject]@{ id = $_; displayName = 'Shared setting' } } }
        $Result = Sync-CIPPReusablePolicySettings -TemplateInfo $script:TemplateInfo -Tenant 'contoso.onmicrosoft.com'
        Should -Invoke Write-LogMessage -Times 1 -Exactly -ParameterFilter { $sev -eq 'Warning' -and $message -like "Multiple reusable settings found with display name 'Shared setting'*first-id" }
        $Result.RawJSON | Should -Be '{"ref":"first-id"}'
    }

    It 'stops when a setting cannot be written' {
        Mock New-GraphGETRequest { }
        Mock New-GraphPOSTRequest { throw 'Graph said no' }
        { Sync-CIPPReusablePolicySettings -TemplateInfo $script:TemplateInfo -Tenant 'contoso.onmicrosoft.com' } | Should -Throw "Failed to deploy reusable setting 'Shared setting': Graph said no"
    }

    It 'does not deploy a template that has no contents' {
        Mock Get-CIPPAzDataTableEntity { [pscustomobject]@{ RowKey = 'tpl-1'; JSON = (@{ RawJSON = '{"displayName":"Shared setting"}' } | ConvertTo-Json) } }
        Mock New-GraphGETRequest { [pscustomobject]@{ id = 'tenant-id'; displayName = 'Shared setting' } }
        $Result = Sync-CIPPReusablePolicySettings -TemplateInfo $script:TemplateInfo -Tenant 'contoso.onmicrosoft.com'
        Should -Invoke New-GraphPOSTRequest -Times 0 -Exactly
        Should -Invoke Write-LogMessage -Times 1 -Exactly -ParameterFilter { $sev -eq 'Warning' -and $message -like '*has no contents*' }
        $Result.RawJSON | Should -Be '{"ref":"tenant-id"}'
    }

    It 'stops when the template has no contents and the tenant has no setting to use' {
        Mock Get-CIPPAzDataTableEntity { [pscustomobject]@{ RowKey = 'tpl-1'; JSON = (@{ RawJSON = '{"displayName":"Shared setting"}' } | ConvertTo-Json) } }
        Mock New-GraphGETRequest { }
        { Sync-CIPPReusablePolicySettings -TemplateInfo $script:TemplateInfo -Tenant 'contoso.onmicrosoft.com' } | Should -Throw "*'Shared setting' has no contents*"
        Should -Invoke New-GraphPOSTRequest -Times 0 -Exactly
    }

    It 'keeps the approval code of a write that is waiting for approval' {
        Mock New-GraphGETRequest { }
        Mock New-GraphPOSTRequest {
            $Pending = [System.Exception]::new('Waiting for approval')
            $Pending.Data['IntuneApprovalCode'] = 'approval-1'
            throw $Pending
        }
        $Thrown = $null
        try { Sync-CIPPReusablePolicySettings -TemplateInfo $script:TemplateInfo -Tenant 'contoso.onmicrosoft.com' } catch { $Thrown = $_ }
        $Thrown.Exception.Data['IntuneApprovalCode'] | Should -Be 'approval-1'
    }

    It 'leaves alone a setting the policy no longer uses' {
        Mock New-GraphGETRequest { }
        $Edited = [pscustomobject]@{ RawJSON = '{"ref":"none"}'; ReusableSettings = $script:TemplateInfo.ReusableSettings }
        $Result = Sync-CIPPReusablePolicySettings -TemplateInfo $Edited -Tenant 'contoso.onmicrosoft.com'
        Should -Invoke New-GraphPOSTRequest -Times 0 -Exactly
        $Result.RawJSON | Should -Be '{"ref":"none"}'
    }

    It '-ReadOnly maps an existing setting that differs without updating it' {
        Mock New-GraphGETRequest { [pscustomobject]@{ id = 'tenant-id'; displayName = 'Shared setting' } }
        $Result = Sync-CIPPReusablePolicySettings -TemplateInfo $script:TemplateInfo -Tenant 'contoso.onmicrosoft.com' -ReadOnly
        Should -Invoke New-GraphPOSTRequest -Times 0 -Exactly
        $Result.RawJSON | Should -Be '{"ref":"tenant-id"}'
    }

    It '-ReadOnly does not create a missing setting' {
        Mock New-GraphGETRequest { }
        $Result = Sync-CIPPReusablePolicySettings -TemplateInfo $script:TemplateInfo -Tenant 'contoso.onmicrosoft.com' -ReadOnly
        Should -Invoke New-GraphPOSTRequest -Times 0 -Exactly
        $Result.RawJSON | Should -Be '{"ref":"src-1"}'
    }

    It 'creates a missing setting without -ReadOnly' {
        Mock New-GraphGETRequest { }
        $Result = Sync-CIPPReusablePolicySettings -TemplateInfo $script:TemplateInfo -Tenant 'contoso.onmicrosoft.com'
        Should -Invoke New-GraphPOSTRequest -Times 1 -Exactly -ParameterFilter { $type -eq 'POST' }
        $Result.RawJSON | Should -Be '{"ref":"created-id"}'
    }
}
