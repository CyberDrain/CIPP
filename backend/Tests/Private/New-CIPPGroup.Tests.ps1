BeforeAll {
    $RepoRoot = Split-Path -Parent (Split-Path -Parent (Split-Path -Parent $PSCommandPath))

    function Get-CIPPTable { param($tablename) @{} }
    function Get-CIPPAzDataTableEntity { param($Filter) }
    function Add-CIPPAzDataTableEntity { param($Entity, [switch]$Force) }
    function Write-LogMessage { param($API, $tenant, $message, $Sev, $User, $LogData) }
    function Get-CippException { param($Exception) @{ NormalizedError = "$Exception" } }
    function Resolve-CIPPGroupOwner { param($Owners, $TenantFilter) }
    function New-GraphPostRequest { param($uri, $tenantid, $type, $body) }
    function New-ExoRequest { param($tenantid, $cmdlet, $cmdParams) }

    . (Join-Path $RepoRoot 'Modules/CIPPCore/Public/New-CIPPGroup.ps1')
}

Describe 'New-CIPPGroup subscribe members' {
    BeforeEach {
        $script:Body = $null
        Mock New-GraphPostRequest { $script:Body = $body | ConvertFrom-Json; [pscustomobject]@{ id = 'new-group' } }
        # What Exchange answers while a new group is still being provisioned
        Mock New-ExoRequest { throw 'We failed to update the unified group. Please try again later.' }
        Mock Start-Sleep { }
    }

    It 'asks for it in the create request, so a slow Exchange cannot fail the group' {
        $Result = New-CIPPGroup -GroupObject ([pscustomobject]@{ displayName = 'Sales'; username = 'sales'; groupType = 'm365'; subscribeMembers = $true }) -TenantFilter 'contoso.com'

        $Result.Success | Should -BeTrue
        $Result.GroupId | Should -Be 'new-group'
        $script:Body.resourceBehaviorOptions | Should -Be @('SubscribeNewGroupMembers')
    }

    It 'does not send it for <Case>' -ForEach @(
        @{ Case = 'a Microsoft 365 group with the setting off'; GroupType = 'm365'; Subscribe = $false }
        @{ Case = 'a security group, which has no mailbox'; GroupType = 'generic'; Subscribe = $true }
    ) {
        $Result = New-CIPPGroup -GroupObject ([pscustomobject]@{ displayName = 'Sales'; username = 'sales'; groupType = $GroupType; subscribeMembers = $Subscribe }) -TenantFilter 'contoso.com'

        $Result.Success | Should -BeTrue
        $script:Body.PSObject.Properties.Name | Should -Not -Contain 'resourceBehaviorOptions'
    }
}
