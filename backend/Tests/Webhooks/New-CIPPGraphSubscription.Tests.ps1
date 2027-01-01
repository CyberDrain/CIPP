BeforeAll {
    $RepoRoot = Split-Path -Parent (Split-Path -Parent (Split-Path -Parent $PSCommandPath))
    . (Join-Path $RepoRoot 'Modules/CIPPCore/Public/Webhooks/New-CIPPGraphSubscription.ps1')

    function Get-CIPPTable { param($TableName) @{} }
    function Get-CIPPAzDataTableEntity { param($Filter) @() }
    function Add-CIPPAzDataTableEntity { param($Entity, [switch]$Force) $script:SavedRow = $Entity }
    function Write-LogMessage { param($headers, $API, $message, $Sev, $tenant) }
    function Get-CIPPHostname { $script:InstanceHostname }
    function Remove-CIPPAzDataTableEntity { param($Entity, [switch]$Force) }
    function New-GraphGetRequest { param($uri, $tenantid, $NoAuthCheck, $scope) }
    function New-GraphPostRequest {
        param($uri, $tenantid, $type, $body, [switch]$verbose)
        $script:PostedBody = $body | ConvertFrom-Json
        [pscustomobject]@{ id = 'sub-1'; notificationUrl = $script:PostedBody.notificationUrl }
    }
}

Describe 'New-CIPPGraphSubscription' {
    BeforeEach {
        $script:PostedBody = $null
        $script:SavedRow = $null
    }

    It 'registers against the stored instance URL rather than the host it was handed' {
        $script:InstanceHostname = 'cipp.codin.ch'

        $Result = New-CIPPGraphSubscription -TenantFilter 'z-ag.ch' -TypeofSubscription 'updated' -BaseURL 'gray-stone-07ecdf810.4.azurestaticapps.net' -Resource 'devices' -EventType 'DeviceUpdate' -Recreate

        $Result | Should -BeLike 'Created Webhook subscription for*'
        $script:PostedBody.notificationUrl | Should -BeLike 'https://cipp.codin.ch/api/PublicWebhooks?*'
        $script:SavedRow.WebhookNotificationUrl | Should -BeLike 'https://cipp.codin.ch/*'
    }

    It 'falls back to the host it was handed when no instance URL is known' {
        $script:InstanceHostname = $null

        New-CIPPGraphSubscription -TenantFilter 'z-ag.ch' -TypeofSubscription 'updated' -BaseURL 'cipp.example.com' -Resource 'devices' -EventType 'DeviceUpdate' -Recreate | Out-Null

        $script:PostedBody.notificationUrl | Should -BeLike 'https://cipp.example.com/api/PublicWebhooks?*'
    }
}

Describe 'New-CIPPGraphSubscription for Partner Center' {
    BeforeEach {
        $script:PostedBody = $null
        $script:SavedRow = $null
        $script:PartnerId = 'b0bdb332-24b4-4b86-b054-d86f4b461da3'
        Mock Remove-CIPPAzDataTableEntity { }
        Mock New-GraphGetRequest { $null }
    }

    It 'authenticates the webhook with a random secret, not the public partner tenant id' {
        New-CIPPGraphSubscription -PartnerCenter -PartnerTenantId $script:PartnerId -BaseURL 'cipp.example.com' | Out-Null

        $Secret = ([uri]$script:PostedBody.WebhookUrl).Query -replace '^.*CIPPID=([^&]+).*$', '$1'
        $Secret | Should -Not -Be $script:PartnerId
        $Secret -as [guid] | Should -Not -BeNullOrEmpty
        $script:SavedRow.PartitionKey | Should -Be $script:PartnerId
        $script:SavedRow.RowKey | Should -Be $Secret
    }

    It 'keeps the stored secret when re-registering' {
        Mock Get-CIPPAzDataTableEntity { [pscustomobject]@{ PartitionKey = $script:PartnerId; RowKey = '5f0c8a31-7b2e-4d69-9a14-3c6e2f8b1d07'; Resource = 'PartnerCenter' } }

        New-CIPPGraphSubscription -PartnerCenter -PartnerTenantId $script:PartnerId -BaseURL 'cipp.example.com' | Out-Null

        $script:PostedBody.WebhookUrl | Should -Be 'https://cipp.example.com/api/PublicWebhooks?CIPPID=5f0c8a31-7b2e-4d69-9a14-3c6e2f8b1d07&Type=PartnerCenter'
        Should -Invoke Remove-CIPPAzDataTableEntity -Times 0
    }

    It 'removes the row keyed on the partner tenant id once the secret is registered' {
        Mock Get-CIPPAzDataTableEntity { [pscustomobject]@{ PartitionKey = $script:PartnerId; RowKey = $script:PartnerId; Resource = 'PartnerCenter' } }

        New-CIPPGraphSubscription -PartnerCenter -PartnerTenantId $script:PartnerId -BaseURL 'cipp.example.com' | Out-Null

        $script:PostedBody.WebhookUrl | Should -Not -BeLike "*CIPPID=$($script:PartnerId)*"
        Should -Invoke Remove-CIPPAzDataTableEntity -Times 1 -ParameterFilter { $Entity.RowKey -eq $script:PartnerId }
    }

    It 'keeps the old row when Partner Center refuses the new URL' {
        Mock Get-CIPPAzDataTableEntity { [pscustomobject]@{ PartitionKey = $script:PartnerId; RowKey = $script:PartnerId; Resource = 'PartnerCenter' } }
        Mock New-GraphPostRequest { throw 'Partner Center returned 403' }

        $Result = New-CIPPGraphSubscription -PartnerCenter -PartnerTenantId $script:PartnerId -BaseURL 'cipp.example.com'

        $Result | Should -BeLike 'Failed*'
        Should -Invoke Remove-CIPPAzDataTableEntity -Times 0
    }
}
