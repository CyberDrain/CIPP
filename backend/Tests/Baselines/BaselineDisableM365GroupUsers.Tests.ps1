# The allowed group must exist: a missing one used to grade as permanent drift that remediation
# could never fix, so every run "remediated" again.

BeforeAll {
    $script:RepoRoot = Split-Path -Parent (Split-Path -Parent (Split-Path -Parent $PSCommandPath))
    function Get-CIPPBaselineCacheRows { param($TenantFilter, $Type, $CollectorType, $CollectorArgs, $Fields) }
    function Test-CIPPBaselineCacheCollected { param($TenantFilter, $Type) }
    function New-GraphBulkRequest { param($tenantid, $Requests) }
    . (Join-Path $script:RepoRoot 'Modules/CIPPBaselines/Public/Helpers/Resolve-CIPPBaselineDirectoryReference.ps1')
    . (Join-Path $script:RepoRoot 'Modules/CIPPBaselines/Public/PrepareHooks/Get-CIPPBaselineDisableM365GroupUsersState.ps1')
    $script:Tenant = 'contoso.onmicrosoft.com'
    $script:GroupId = '11111111-1111-1111-1111-111111111111'
}

Describe 'Get-CIPPBaselineDisableM365GroupUsersState' {
    BeforeEach {
        Mock Get-CIPPBaselineCacheRows {
            if ($Type -eq 'Groups') { return @([PSCustomObject]@{ id = $script:GroupId; displayName = 'Group Creators' }) }
            @([PSCustomObject]@{ id = 'setting-1'; displayName = 'Group.Unified'; values = @(
                        [PSCustomObject]@{ name = 'EnableGroupCreation'; value = 'false' }
                        [PSCustomObject]@{ name = 'GroupCreationAllowedGroupId'; value = $script:GroupId }
                    ) })
        }
        Mock New-GraphBulkRequest { foreach ($Request in $Requests) { @{ id = $Request.id; status = 200; body = @{ value = @() } } } }
    }

    It 'resolves the allowed group and grades it compliant' {
        $Prepared = Get-CIPPBaselineDisableM365GroupUsersState -Item ([PSCustomObject]@{ Variables = [PSCustomObject]@{ AllowedGroupName = 'Group Creators' } }) -TenantFilter $script:Tenant
        $Prepared.Current.allowedGroupCorrect | Should -BeTrue
        $Prepared.Current.resolvedGroupId | Should -Be $script:GroupId
    }

    It 'refuses to grade an allowed group that does not exist' {
        $Prepared = Get-CIPPBaselineDisableM365GroupUsersState -Item ([PSCustomObject]@{ Variables = [PSCustomObject]@{ AllowedGroupName = 'Nobody' } }) -TenantFilter $script:Tenant
        $Prepared.Current | Should -BeNullOrEmpty
        $Prepared.ConfigError | Should -BeTrue
        $Prepared.NoDataReason | Should -Be "no group named 'Nobody' exists in this tenant"
    }
}
