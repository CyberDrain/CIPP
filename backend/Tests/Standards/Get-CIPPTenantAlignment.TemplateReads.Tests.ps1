# Alignment reads only the ids and Package of the Intune, CA and reusable settings templates, so their JSON stays on the
# table. Without split markers in the projection a split template arrives as raw rows, which must fold into one template.

BeforeAll {
    $RepoRoot = Split-Path -Parent (Split-Path -Parent (Split-Path -Parent $PSCommandPath))

    function Get-CippTable { param($tablename) @{ TableName = $tablename } }
    function Get-CIPPAzDataTableEntity { param($TableName, $Filter, $Property) }
    function Get-TenantGroups { param() }
    function Get-Tenants { param([switch]$IncludeErrors) }
    function Get-CIPPTenantLookup { param() }
    function Get-CIPPTenantDriftState { param($TenantFilter, $Lookup) }
    function Write-LogMessage { param($API, $tenant, $message, $sev, $LogData) }

    . (Join-Path $RepoRoot 'Modules/CIPPCore/Public/Functions/Get-CIPPTenantAlignment.ps1')

    $script:Tenant = 'contoso.onmicrosoft.com'
    $script:Template = [pscustomobject]@{
        RowKey = 'std-1'
        GUID   = 'std-1'
        JSON   = @{
            templateName = 'Tags'
            tenantFilter = @(@{ value = 'AllTenants'; type = 'Tenant' })
            standards    = @{
                IntuneTemplate            = @(
                    @{ 'TemplateList-Tags' = @(@{ value = 'PkgA' }); action = @(@{ value = 'Report' }) }
                    @{ TemplateList = @{ value = 'big'; label = 'Big' }; action = @(@{ value = 'Report' }) }
                    @{ TemplateList = @{ value = 'gone'; label = 'Gone' }; action = @(@{ value = 'Report' }) }
                )
                ConditionalAccessTemplate = @(@{ 'TemplateList-Tags' = @(@{ value = 'CaPkg' }); action = @(@{ value = 'Report' }) })
            }
        } | ConvertTo-Json -Depth 10
    }
    function script:New-TemplateRow { param($RowKey, $Package, $GUID) [pscustomobject]@{ PartitionKey = 'IntuneTemplate'; RowKey = $RowKey; GUID = $GUID; Package = $Package } }
}

Describe 'Get-CIPPTenantAlignment template reads' {
    BeforeEach {
        Mock Get-TenantGroups { @() }
        Mock Get-CIPPAzDataTableEntity {
            switch -Wildcard ($Filter) {
                "*StandardsTemplateV2*" { return @($script:Template) }
                "*'IntuneTemplate'*" {
                    return @(
                        New-TemplateRow 'big' 'PkgB' 'big'
                        New-TemplateRow 'big-part1' $null $null
                        New-TemplateRow 'intune-1' 'PkgA' 'intune-1'
                        # Written by the old splitter: Package on the last part row, the root has none
                        New-TemplateRow 'legacy' $null 'legacy'
                        New-TemplateRow 'legacy-part1' 'PkgA' $null
                        # The root's Package wins over a stale copy on a part row
                        New-TemplateRow 'moved' 'PkgC' 'moved'
                        New-TemplateRow 'moved-part1' 'PkgA' $null
                    )
                }
                "*'CATemplate'*" { return @([pscustomobject]@{ PartitionKey = 'CATemplate'; RowKey = 'ca-1'; GUID = 'ca-1'; Package = 'CaPkg' }) }
                "PartitionKey eq '$($script:Tenant)'" {
                    return @([pscustomobject]@{ PartitionKey = $script:Tenant; RowKey = 'standards.IntuneTemplate.intune-1'; Value = $true; TimeStamp = [datetimeoffset]::UtcNow; LicenseAvailable = $true; CurrentValue = ''; ExpectedValue = '' })
                }
                default { return @() }
            }
        }
        $script:Result = @(Get-CIPPTenantAlignment -TenantFilter $script:Tenant)[0]
        $script:Names = @($script:Result.ComparisonDetails.StandardName)
    }

    It 'reads each template partition by key with ids and Package only' {
        foreach ($Partition in 'IntuneTemplate', 'CATemplate', 'IntuneReusableSettingTemplate') {
            Should -Invoke Get-CIPPAzDataTableEntity -Times 1 -Exactly -ParameterFilter {
                $Filter -ceq "PartitionKey eq '$Partition'" -and (($Property | Sort-Object) -join ',') -ceq 'GUID,Package,PartitionKey,RowKey'
            }
        }
    }

    It 'expands a tag to every template carrying the Package, including one whose Package sits on a part row' {
        $script:Names | Should -Contain 'standards.IntuneTemplate.intune-1'
        $script:Names | Should -Contain 'standards.IntuneTemplate.legacy'
        $script:Names | Should -Contain 'standards.ConditionalAccessTemplate.ca-1'
    }

    It 'never names a part row as a template' {
        @($script:Names | Where-Object { $_ -match '-part\d+$' }) | Should -BeNullOrEmpty
    }

    It 'takes the root row''s Package over a part row''s' {
        $script:Names | Should -Not -Contain 'standards.IntuneTemplate.moved'
    }

    It 'still finds a split template referenced by id and still flags a deleted one' {
        $Big = @($script:Result.ComparisonDetails).Where({ $_.StandardName -eq 'standards.IntuneTemplate.big' })[0]
        $Gone = @($script:Result.ComparisonDetails).Where({ $_.StandardName -eq 'standards.IntuneTemplate.gone' })[0]
        "$($Big.StandardValue)" | Should -Not -Match 'no longer exists'
        "$($Gone.StandardValue)" | Should -Match 'no longer exists'
    }
}

Describe 'Baseline Intune template reads' {
    BeforeAll {
        function Repair-CIPPIntuneTemplateNesting { param($Template, $Table) $Template }
        . (Join-Path $RepoRoot 'Modules/CIPPCore/Public/ConvertTo-CIPPODataFilterValue.ps1')
        . (Join-Path $RepoRoot 'Modules/CIPPBaselines/Public/PrepareHooks/Get-CIPPBaselineIntuneTemplateState.ps1')
        . (Join-Path $RepoRoot 'Modules/CIPPBaselines/Public/Executors/Invoke-CIPPBaselineIntuneTemplate.ps1')
    }
    BeforeEach {
        Mock Get-CIPPAzDataTableEntity { }
    }

    It 'the prepare hook reads only the referenced template''s RowKey range' {
        { Get-CIPPBaselineIntuneTemplateState -Item @{ Variables = @{ intuneTemplate = "4d92.Intune'Template.json" } } -TenantFilter 'contoso.com' } | Should -Throw '*not found*'
        Should -Invoke Get-CIPPAzDataTableEntity -Times 1 -Exactly -ParameterFilter {
            $Filter -ceq "PartitionKey eq 'IntuneTemplate' and RowKey ge '4d92.Intune''Template.json' and RowKey lt '4d92.Intune''Template.json~'"
        }
    }

    It 'the executor reads only the referenced template''s RowKey range' {
        { Invoke-CIPPBaselineIntuneTemplate -Remediate @{ intuneTemplate = 'abc' } -TenantFilter 'contoso.com' } | Should -Throw '*not found*'
        Should -Invoke Get-CIPPAzDataTableEntity -Times 1 -Exactly -ParameterFilter {
            $Filter -ceq "PartitionKey eq 'IntuneTemplate' and RowKey ge 'abc' and RowKey lt 'abc~'"
        }
    }
}
