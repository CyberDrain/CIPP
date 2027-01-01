# Adding someone to one of these groups gives them admin access (in customer tenants through GDAP, or in CIPP through
# the user sync), so only a caller who may manage privileged users may do it.

BeforeAll {
    $RepoRoot = Split-Path -Parent (Split-Path -Parent (Split-Path -Parent $PSCommandPath))
    . (Join-Path $RepoRoot 'Modules/CIPPCore/Public/Authentication/Test-CippPrivilegedGroup.ps1')
    . (Join-Path $RepoRoot 'Modules/CIPPCore/Public/ConvertTo-CIPPODataFilterValue.ps1')
    function Get-CIPPTable { param($TableName) @{ TableName = $TableName } }
    function Get-CIPPAzDataTableEntity { param($TableName, $Filter) }
}

Describe 'Test-CippPrivilegedGroup' {
    BeforeEach {
        Mock Get-CIPPAzDataTableEntity {
            if ($TableName -eq 'GDAPRoles' -and $Filter -eq "PartitionKey eq 'Roles' and GroupId eq 'gdap-group'") { [pscustomobject]@{ GroupId = 'gdap-group' } }
            if ($TableName -eq 'AccessRoleGroups' -and $Filter -eq "PartitionKey eq 'AccessRoleGroups' and GroupId eq 'cipp-role-group'") { [pscustomobject]@{ GroupId = 'cipp-role-group' } }
        }
    }

    It 'protects <Case>' -ForEach @(
        @{ Case = 'a group that holds Entra roles'; Id = 'any'; Name = 'Admins'; Assignable = $true }
        @{ Case = 'AdminAgents'; Id = 'any'; Name = 'AdminAgents'; Assignable = $false }
        @{ Case = 'HelpdeskAgents'; Id = 'any'; Name = 'HelpdeskAgents'; Assignable = $false }
        @{ Case = 'a GDAP role group CIPP mapped'; Id = 'gdap-group'; Name = 'M365 GDAP Exchange Administrator'; Assignable = $false }
        @{ Case = 'a group mapped to a CIPP role'; Id = 'cipp-role-group'; Name = 'CIPP Super Admin'; Assignable = $false }
    ) {
        Test-CippPrivilegedGroup -GroupId $Id -DisplayName $Name -IsAssignableToRole $Assignable | Should -BeTrue
    }

    It 'leaves an ordinary group alone' {
        Test-CippPrivilegedGroup -GroupId 'sales-group' -DisplayName 'Sales' -IsAssignableToRole $false | Should -BeFalse
    }
}
