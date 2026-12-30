# Show Usage on the tenant groups page lists what still depends on a group, including other dynamic groups.

BeforeAll {
    $RepoRoot = Split-Path -Parent (Split-Path -Parent (Split-Path -Parent $PSCommandPath))

    class HttpResponseContext {
        [int]$StatusCode
        [object]$Body
    }
    $TypeAccelerators = [PowerShell].Assembly.GetType('System.Management.Automation.TypeAccelerators')
    if (-not ([System.Management.Automation.PSTypeName]'HttpStatusCode').Type) {
        $TypeAccelerators::Add('HttpStatusCode', [System.Net.HttpStatusCode])
    }

    function Get-TenantGroups { [CmdletBinding()] param($GroupId, [switch]$SkipCache) $script:Groups }
    function Test-CIPPAccess { param($Request, [switch]$GroupList) @('AllGroups') }
    function Get-CippTable { param($TableName) @{} }
    function Get-CIPPAzDataTableEntity { [CmdletBinding()] param($Filter, $Property) }

    . (Join-Path $RepoRoot 'Modules/CIPPHTTP/Public/Entrypoints/HTTP Functions/CIPP/Settings/Invoke-ListTenantGroups.ps1')
}

Describe 'Invoke-ListTenantGroups usage by dynamic groups' {
    It 'lists the dynamic group on every group its rule names (<Operator>)' -ForEach @(
        @{ Operator = 'eq'; Value = [pscustomobject]@{ label = 'A'; value = 'group-a' }; Used = @('group-a') }
        @{ Operator = 'in'; Value = @([pscustomobject]@{ label = 'A'; value = 'group-a' }, [pscustomobject]@{ label = 'B'; value = 'group-b' }); Used = @('group-a', 'group-b') }
    ) {
        $script:Groups = @(
            [pscustomobject]@{ Id = 'group-a'; Name = 'A'; GroupType = 'static'; DynamicRules = @() }
            [pscustomobject]@{ Id = 'group-b'; Name = 'B'; GroupType = 'static'; DynamicRules = @() }
            [pscustomobject]@{ Id = 'group-dynamic'; Name = 'Dynamic'; GroupType = 'dynamic'; DynamicRules = @(
                    [pscustomobject]@{ property = 'delegatedAccessStatus'; operator = 'eq'; value = [pscustomobject]@{ value = 'directTenant' } }
                    [pscustomobject]@{ property = 'tenantGroupMember'; operator = $Operator; value = $Value }
                )
            }
        )
        $Results = (Invoke-ListTenantGroups -Request ([pscustomobject]@{ Query = [pscustomobject]@{ includeUsage = 'true' }; Body = $null; Headers = @{} }) -TriggerMetadata $null).Body.Results

        @($Results.Where({ $_.Usage.Count -gt 0 }).Id) | Should -Be $Used
        $Results[0].Usage[0].UsedIn | Should -Be 'Dynamic Group Rule'
        $Results[0].Usage[0].Name | Should -Be 'Dynamic'
    }
}
