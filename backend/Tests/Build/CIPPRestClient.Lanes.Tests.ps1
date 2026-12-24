BeforeAll {
    $RepoRoot = Split-Path -Parent (Split-Path -Parent (Split-Path -Parent $PSCommandPath))
    Add-Type -Path (Join-Path $RepoRoot 'Shared/CIPPSharp/bin/CIPPSharp.dll')
    $Flags = [System.Reflection.BindingFlags]'NonPublic,Static'
    $null = [CIPP.CIPPRestClient].GetMethod('EnsureClientsAsync', $Flags).Invoke($null, @()).GetAwaiter().GetResult()
    $script:Select = [CIPP.CIPPRestClient].GetMethod('SelectClient', $Flags)
    function Get-Lane([string]$Uri) { $script:Select.Invoke($null, @($Uri, $false)).Item2 }
}

Describe 'CIPPRestClient lane routing' {
    It 'gives the Management Activity API its own lane' {
        Get-Lane 'https://manage.office.com/api/v1.0/00000000-0000-0000-0000-000000000000/activity/feed/subscriptions/content' | Should -Be 'ManageApi'
        Get-Lane 'https://MANAGE.office.com/api/v1.0/x/activity/feed/audit/y' | Should -Be 'ManageApi'
    }

    It 'keeps the other admin plane hosts on the shared admin plane lane' {
        Get-Lane 'https://admin.microsoft.com/admin/api/x' | Should -Be 'AdminPlane'
        Get-Lane 'https://reports.office.com/x' | Should -Be 'AdminPlane'
    }

    It 'does not move Graph or Exchange' {
        Get-Lane 'https://graph.microsoft.com/v1.0/users' | Should -Be 'Graph'
        Get-Lane 'https://outlook.office365.com/adminapi/beta/x' | Should -Be 'Exo'
    }
}
