BeforeAll {
    $script:RepoRoot = Split-Path -Parent (Split-Path -Parent (Split-Path -Parent $PSCommandPath))
    function New-CIPPDbRequest { param($TenantFilter, $Type, $Fields) }
    function Get-CIPPBaselineCacheRows { param($TenantFilter, $Type, $CollectorType, $Fields) }
    . (Join-Path $script:RepoRoot 'Modules/CIPPBaselines/Public/PrepareHooks/Get-CIPPBaselineDisablePOPIMAPState.ps1')
    $script:Definition = Get-Content (Join-Path $script:RepoRoot 'Config/BaselineStandards/Exchange Standards/DisablePOPIMAP.json') -Raw | ConvertFrom-Json
    $script:Tenant = 'contoso.onmicrosoft.com'

    function New-Plan { param($Name, $Pop, $Imap) [PSCustomObject]@{ Name = $Name; Identity = $Name; PopEnabled = $Pop; ImapEnabled = $Imap } | ConvertTo-Json | ConvertFrom-Json }
    function New-Mailbox { param($Smtp, $Pop, $Imap) [PSCustomObject]@{ Guid = "guid-$Smtp"; PrimarySmtpAddress = $Smtp; PopEnabled = $Pop; ImapEnabled = $Imap } | ConvertTo-Json | ConvertFrom-Json }
}

Describe 'Get-CIPPBaselineDisablePOPIMAPState' {
    It 'flags plans and mailboxes with either protocol on, and skips excluded mailboxes' {
        Mock New-CIPPDbRequest { @(New-Plan 'Plan-A' $true $false; New-Plan 'Plan-B' $false $false; New-Plan 'Plan-C' $false $true) }
        Mock Get-CIPPBaselineCacheRows { @(
                New-Mailbox 'b@contoso.com' $true $true
                New-Mailbox 'off@contoso.com' $false $false
                New-Mailbox 'a@contoso.com' $false $true
                New-Mailbox 'Svc@contoso.com' $true $true
                New-Mailbox 'app@contoso.com' $true $false
            ) }
        $Item = @{ Variables = [PSCustomObject]@{ excludedMailboxes = @([PSCustomObject]@{ label = 'svc'; value = 'svc@contoso.com' }, 'APP@contoso.com') } }
        $Current = (Get-CIPPBaselineDisablePOPIMAPState -Item $Item -TenantFilter $script:Tenant).Current
        $Current.mailboxPlans | Should -Be @('Plan-A', 'Plan-C')
        @($Current.planTargets.id) | Should -Be @('Plan-A', 'Plan-C')
        $Current.mailboxes | Should -Be @('a@contoso.com', 'b@contoso.com')
        @($Current.mailboxTargets.id | Sort-Object) | Should -Be @('guid-a@contoso.com', 'guid-b@contoso.com')
        Should -Invoke Get-CIPPBaselineCacheRows -Times 1 -Exactly -ParameterFilter { $Type -eq 'CASMailbox' -and $CollectorType -eq 'CASMailboxes' }
    }

    It 'returns empty lists, with both sweep sets present, when everything is off' {
        Mock New-CIPPDbRequest { @(New-Plan 'Plan-A' $false $false) }
        Mock Get-CIPPBaselineCacheRows { @(New-Mailbox 'a@contoso.com' $false $false) }
        $Current = (Get-CIPPBaselineDisablePOPIMAPState -Item @{ Variables = [PSCustomObject]@{} } -TenantFilter $script:Tenant).Current
        @($Current.mailboxPlans).Count | Should -Be 0
        @($Current.mailboxes).Count | Should -Be 0
        $Current.PSObject.Properties.Name | Should -Contain 'planTargets'
        $Current.PSObject.Properties.Name | Should -Contain 'mailboxTargets'
    }

    It 'reports No Data when the plan cache is empty or the mailbox cache cannot be read' {
        Mock New-CIPPDbRequest { @() }
        (Get-CIPPBaselineDisablePOPIMAPState -Item @{ Variables = $null } -TenantFilter $script:Tenant).Current | Should -BeNullOrEmpty
        Mock New-CIPPDbRequest { @(New-Plan 'Plan-A' $true $true) }
        Mock Get-CIPPBaselineCacheRows { @() }
        $Prepared = Get-CIPPBaselineDisablePOPIMAPState -Item @{ Variables = $null } -TenantFilter $script:Tenant
        $Prepared.Current | Should -BeNullOrEmpty
        $Prepared.NoDataReason | Should -Not -BeNullOrEmpty
    }
}

Describe 'DisablePOPIMAP definition' {
    It 'turns both protocols off on the plans and on the mailboxes the hook names' {
        $Writes = @($script:Definition.remediate.writes)
        $script:Definition.remediate.executor | Should -Be 'ExoBulkSweep'
        ($Writes | ForEach-Object { "$($_.from)>$($_.cmdlet)" }) -join ',' | Should -Be 'planTargets>Set-CASMailboxPlan,mailboxTargets>Set-CASMailbox'
        foreach ($Write in $Writes) {
            $Write.params.Identity | Should -Be '%id%'
            $Write.params.PopEnabled | Should -BeExactly $false
            $Write.params.ImapEnabled | Should -BeExactly $false
        }
        @($script:Definition.remediate.refreshCache) | Should -Be @('ExoCASMailboxPlans', 'CASMailboxes')
    }
}
