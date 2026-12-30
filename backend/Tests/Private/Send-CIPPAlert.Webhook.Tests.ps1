# Pester tests for the webhook channel's destination and header checks in Send-CIPPAlert.

BeforeAll {
    $RepoRoot = Split-Path -Parent (Split-Path -Parent (Split-Path -Parent $PSCommandPath))

    function Get-CIPPTable { param($TableName) }
    function Get-CIPPAzDataTableEntity { param($Context, $Filter) }
    function Add-CIPPAzDataTableEntity { param($Entity) }
    function Get-CippKeyVaultName { 'vault' }
    function Get-CippKeyVaultSecret { 'placeholder-token' }
    function Remove-ExtensionAPIKey { param($Extension) }
    function Write-LogMessage { param($API, $tenant, $message, $sev, $headers, $LogData) }
    function Get-CIPPTextReplacement { param($TenantFilter, $Text, [switch]$EscapeForJson) $Text }
    function Get-NormalizedError { param($message) $message }
    # A plain function, not a Mock: the status and header variables must land in the caller's scope.
    function Invoke-CIPPRestMethod {
        param($Uri, $Method, $Body, $Headers, $ContentType, $StatusCodeVariable, $ResponseHeadersVariable, [switch]$SkipHttpErrorCheck, $MaximumRedirection)
        $script:Sent.Add([pscustomobject]@{ Uri = $Uri; Method = $Method; Body = $Body; Headers = $Headers; MaximumRedirection = $MaximumRedirection })
        $Status = if ($script:Statuses.Count) { $script:Statuses.Dequeue() } else { 200 }
        if ($Status -is [System.Exception] -or $Status -is [System.Management.Automation.ErrorRecord]) { throw $Status }
        $Next = $script:Redirects[$Uri]
        Set-Variable -Name $StatusCodeVariable -Value $(if ($Next) { $script:RedirectStatus } else { $Status }) -Scope 1
        Set-Variable -Name $ResponseHeadersVariable -Value $(if ($Next) { @{ Location = $Next } } else { @{} }) -Scope 1
    }
    function Get-ExtensionAPIKey { param($Extension, $Address) "placeholder-secret-for-$Address" }

    . (Join-Path $RepoRoot 'Modules/CIPPCore/Public/Assert-CIPPWebhookDestination.ps1')
    . (Join-Path $RepoRoot 'Modules/CIPPCore/Public/GraphHelper/Get-CippException.ps1')
    . (Join-Path $RepoRoot 'Modules/CIPPCore/Public/Send-CIPPAlert.ps1')
    . (Join-Path $RepoRoot 'Modules/CIPPCore/Public/Set-CIPPNotificationConfig.ps1')
}

Describe 'Send-CIPPAlert -Type webhook' {
    BeforeEach {
        Mock Get-CIPPTable { @{ Context = 'ctx' } }
        Mock Write-LogMessage { }
        Mock Start-Sleep { }
        $script:Sent = [System.Collections.Generic.List[object]]::new()
        $script:Statuses = [System.Collections.Generic.Queue[object]]::new()
        $script:Redirects = @{}
        $script:RedirectStatus = 307
        $script:Config = [pscustomobject]@{
            webhook            = 'https://8.8.8.8/hook'
            webhookAuthType    = 'customheaders'
            webhookAuthHeaders = '{"X-Api-Key":"k","x-ms-client-principal":"forged","X-MS-CLIENT-PRINCIPAL-NAME":"a","X-Forwarded-For":"1.2.3.4","Host":"localhost"}'
        }
        Mock Get-CIPPAzDataTableEntity {
            if ($Filter -like '*CippNotifications*') { return $script:Config }
            return $null
        }
    }

    It 'sends to a public https destination with automatic redirects off' {
        Send-CIPPAlert -Type 'webhook' -Title 'T' -JSONContent '{"a":1}' -TenantFilter 'contoso.onmicrosoft.com' | Out-Null
        $script:Sent.Count | Should -Be 1
        $script:Sent[0].Uri | Should -Be 'https://8.8.8.8/hook'
        $script:Sent[0].MaximumRedirection | Should -Be 0
    }

    It 'reads the Cloudflare secret for the saved webhook address' {
        Mock Get-CIPPAzDataTableEntity {
            if ($Filter -like '*CippNotifications*') { return $script:Config }
            [pscustomobject]@{ config = '{"CFZTNA":{"Enabled":true,"WebhookEnabled":true,"ClientId":"placeholder-client"}}' }
        }
        Send-CIPPAlert -Type 'webhook' -Title 'T' -JSONContent '{"a":1}' -TenantFilter 'contoso.onmicrosoft.com' | Out-Null
        $script:Sent[0].Headers.'CF-Access-Client-Secret' | Should -Be 'placeholder-secret-for-https://8.8.8.8/hook'
    }

    It 'drops sign-in, forwarding and host headers but keeps the others' {
        Send-CIPPAlert -Type 'webhook' -Title 'T' -JSONContent '{"a":1}' -TenantFilter 'contoso.onmicrosoft.com' | Out-Null
        $Names = @($script:Sent[0].Headers.Keys)
        $Names | Should -Contain 'X-Api-Key'
        $Names | Where-Object { $_ -match '^(x-ms-client-principal|x-forwarded-|host$)' } | Should -BeNullOrEmpty
    }

    It 'drops a blocked name set as the single API key header' {
        $script:Config = [pscustomobject]@{ webhook = 'https://8.8.8.8/hook'; webhookAuthType = 'apikey'; webhookAuthHeaderName = 'X-MS-Client-Principal'; webhookAuthHeaderValue = 'forged' }
        Send-CIPPAlert -Type 'webhook' -Title 'T' -JSONContent '{"a":1}' -TenantFilter 'contoso.onmicrosoft.com' | Out-Null
        $script:Sent.Count | Should -Be 1
        @($script:Sent[0].Headers.Keys) | Should -Not -Contain 'X-MS-Client-Principal'
    }

    It 'does not send to <_>' -ForEach @(
        'https://127.0.0.1:8080/api/ExecCustomRole'
        'http://8.8.8.8/hook'
        'https://169.254.169.254/metadata'
    ) {
        $script:Config.webhook = $_
        $Result = Send-CIPPAlert -Type 'webhook' -Title 'T' -JSONContent '{"a":1}' -TenantFilter 'contoso.onmicrosoft.com'
        $script:Sent.Count | Should -Be 0
        $Result | Should -Match 'Webhook URL'
    }

    It 'follows a redirect to another public destination, including a relative one' {
        $script:Redirects = @{ 'https://8.8.8.8/hook' = '/moved'; 'https://8.8.8.8/moved' = 'https://1.1.1.1/final' }
        $Result = Send-CIPPAlert -Type 'webhook' -Title 'T' -JSONContent '{"a":1}' -TenantFilter 'contoso.onmicrosoft.com'
        $script:Sent.Uri | Should -Be @('https://8.8.8.8/hook', 'https://8.8.8.8/moved', 'https://1.1.1.1/final')
        $Result | Should -Match 'status code: 200'
    }

    It 'repeats the POST with its body on a <_> redirect' -ForEach @(307, 308) {
        $script:RedirectStatus = $_
        $script:Redirects = @{ 'https://8.8.8.8/hook' = 'https://1.1.1.1/final' }
        Send-CIPPAlert -Type 'webhook' -Title 'T' -JSONContent '{"a":1}' -TenantFilter 'contoso.onmicrosoft.com' | Should -Match 'status code: 200'
        $script:Sent[1].Method | Should -Be 'POST'
        $script:Sent[1].Body | Should -Not -BeNullOrEmpty
    }

    It 'continues as a GET without the body on a <_> redirect' -ForEach @(301, 302, 303) {
        $script:RedirectStatus = $_
        $script:Redirects = @{ 'https://8.8.8.8/hook' = 'https://1.1.1.1/result' }
        Send-CIPPAlert -Type 'webhook' -Title 'T' -JSONContent '{"a":1}' -TenantFilter 'contoso.onmicrosoft.com' | Should -Match 'status code: 200'
        $script:Sent.Count | Should -Be 2
        $script:Sent[1].Method | Should -Be 'GET'
        $script:Sent[1].Body | Should -BeNullOrEmpty
    }

    It 'sends no stored credentials or headers after a <_> redirect to another host' -ForEach @(302, 307) {
        $script:RedirectStatus = $_
        $script:Config = [pscustomobject]@{ webhook = 'https://8.8.8.8/hook'; webhookAuthType = 'bearer'; webhookAuthToken = 'placeholder-bearer' }
        Mock Get-CIPPAzDataTableEntity {
            if ($Filter -like '*CippNotifications*') { return $script:Config }
            [pscustomobject]@{ config = '{"CFZTNA":{"Enabled":true,"WebhookEnabled":true,"ClientId":"placeholder-client"}}' }
        }
        $script:Redirects = @{ 'https://8.8.8.8/hook' = 'https://1.1.1.1/final' }
        Send-CIPPAlert -Type 'webhook' -Title 'T' -JSONContent '{"a":1}' -TenantFilter 'contoso.onmicrosoft.com' | Should -Match 'status code: 200'
        $script:Sent[0].Headers.Authorization | Should -Be 'Bearer placeholder-bearer'
        $script:Sent[0].Headers.'CF-Access-Client-Secret' | Should -Not -BeNullOrEmpty
        $script:Sent[1].Uri | Should -Be 'https://1.1.1.1/final'
        $script:Sent[1].Headers | Should -BeNullOrEmpty
    }

    It 'keeps the headers on a redirect within the same host' {
        $script:Redirects = @{ 'https://8.8.8.8/hook' = '/moved' }
        Send-CIPPAlert -Type 'webhook' -Title 'T' -JSONContent '{"a":1}' -TenantFilter 'contoso.onmicrosoft.com' | Should -Match 'status code: 200'
        $script:Sent[1].Headers.'X-Api-Key' | Should -Be 'k'
    }

    It 'does not follow a 303 redirect to a local address' {
        $script:RedirectStatus = 303
        $script:Redirects = @{ 'https://8.8.8.8/hook' = 'https://127.0.0.1:8080/api/me' }
        Send-CIPPAlert -Type 'webhook' -Title 'T' -JSONContent '{"a":1}' -TenantFilter 'contoso.onmicrosoft.com' | Should -Match 'Webhook URL'
        $script:Sent.Count | Should -Be 1
    }

    It 'does not follow a redirect to <_>' -ForEach @('https://127.0.0.1:8080/api/ExecCustomRole', 'http://1.1.1.1/plain', 'https://169.254.169.254/metadata') {
        $script:Redirects = @{ 'https://8.8.8.8/hook' = $_ }
        $Result = Send-CIPPAlert -Type 'webhook' -Title 'T' -JSONContent '{"a":1}' -TenantFilter 'contoso.onmicrosoft.com'
        $script:Sent.Count | Should -Be 1
        $Result | Should -Match 'Webhook URL'
    }

    It 'stops after three redirects' {
        $script:Redirects = @{ 'https://8.8.8.8/hook' = '/1'; 'https://8.8.8.8/1' = '/2'; 'https://8.8.8.8/2' = '/3'; 'https://8.8.8.8/3' = '/4'; 'https://8.8.8.8/4' = '/5' }
        $Result = Send-CIPPAlert -Type 'webhook' -Title 'T' -JSONContent '{"a":1}' -TenantFilter 'contoso.onmicrosoft.com'
        $script:Sent.Count | Should -Be 4
        $Result | Should -Match 'status code 307'
    }

    It 'checks an alternate webhook the same way' {
        $Result = Send-CIPPAlert -Type 'webhook' -Title 'T' -JSONContent '{"a":1}' -TenantFilter 'contoso.onmicrosoft.com' -altWebhook 'https://10.0.0.5/hook'
        $script:Sent.Count | Should -Be 0
        $Result | Should -Match 'Webhook URL'
    }

    It 'sends no stored credentials to an alternate webhook URL' {
        $script:Config = [pscustomobject]@{ webhook = 'https://8.8.8.8/hook'; webhookAuthType = 'bearer'; webhookAuthToken = 'stored-token' }
        Send-CIPPAlert -Type 'webhook' -Title 'T' -JSONContent '{"a":1}' -TenantFilter 'contoso.onmicrosoft.com' -altWebhook 'https://1.1.1.1/other' | Out-Null
        $script:Sent.Count | Should -Be 1
        $script:Sent[0].Uri | Should -Be 'https://1.1.1.1/other'
        $script:Sent[0].Headers.Authorization | Should -BeNullOrEmpty
    }

    It 'still sends stored credentials when the alternate URL is the configured one' {
        $script:Config = [pscustomobject]@{ webhook = 'https://8.8.8.8/hook'; webhookAuthType = 'bearer'; webhookAuthToken = 'stored-token' }
        Send-CIPPAlert -Type 'webhook' -Title 'T' -JSONContent '{"a":1}' -TenantFilter 'contoso.onmicrosoft.com' -altWebhook 'https://8.8.8.8/hook' | Out-Null
        $script:Sent[0].Headers.Authorization | Should -Be 'Bearer stored-token'
    }

    It 'sends the stored token only to the address it was saved for when a new address is saved <Name>' -ForEach @(
        @{ Name = 'without entering it again'; Type = 'Bearer'; Uri = 'https://8.8.8.8/hook'; Authorization = 'Bearer placeholder-token' }
        @{ Name = 'with authentication set to None'; Type = 'None'; Uri = 'https://1.1.1.1/hook'; Authorization = $null }
    ) {
        $script:Config = [pscustomobject]@{ webhook = 'https://8.8.8.8/hook'; webhookAuthType = 'bearer'; webhookAuthToken = 'SentToKeyVault' }
        Mock Get-CIPPAzDataTableEntity {
            if ($Filter -like '*CIPPNotificationsWebhookAuthToken*') { return [pscustomobject]@{ APIKey = 'placeholder-token' } }
            if ($Filter -like '*CippNotifications*') { return $script:Config }
        }
        Mock Add-CIPPAzDataTableEntity { $script:Config = [pscustomobject]$Entity }

        $null = Set-CIPPNotificationConfig -webhook 'https://1.1.1.1/hook' -webhookAuthType $Type -webhookAuthToken 'SentToKeyVault'
        Send-CIPPAlert -Type 'webhook' -Title 'T' -JSONContent '{"a":1}' -TenantFilter 'contoso.onmicrosoft.com' | Out-Null

        $script:Sent[0].Uri | Should -Be $Uri
        $script:Sent[0].Headers.Authorization | Should -Be $Authorization
    }

    It 'retries after a 500 answer' {
        $script:Statuses.Enqueue(500)
        Send-CIPPAlert -Type 'webhook' -Title 'T' -JSONContent '{"a":1}' -TenantFilter 'contoso.onmicrosoft.com' | Should -Match 'status code: 200'
        $script:Sent.Count | Should -Be 2
    }

    It 'retries after a failed connection' {
        $script:Statuses.Enqueue([System.Net.Http.HttpRequestException]::new('No such host is known.'))
        Send-CIPPAlert -Type 'webhook' -Title 'T' -JSONContent '{"a":1}' -TenantFilter 'contoso.onmicrosoft.com' | Should -Match 'status code: 200'
        $script:Sent.Count | Should -Be 2
    }

    It 'names only the host of the webhook in logs and in the result when the receiver <Name>' -ForEach @(
        @{ Name = 'accepts it'; Answers = @(200); Sends = 1 }
        @{ Name = 'refuses it'; Answers = @(404); Sends = 1 }
        @{ Name = 'fails every attempt'; Answers = @(500, 500, 500, 500); Sends = 4 }
        @{ Name = 'times out'; Answers = @('timeout'); Sends = 1 }
        @{ Name = 'times out after a redirect'; Answers = @(200, 'timeout'); Sends = 2; Redirect = 'https://1.1.1.1/moved%20here/placeholder-secret-path-0123456789' }
    ) {
        $Url = 'https://8.8.8.8/services/placeholder-secret-path-0123456789'
        $script:Config = [pscustomobject]@{ webhook = $Url }
        if ($Redirect) { $script:Redirects = @{ $Url = $Redirect } }
        foreach ($Answer in $Answers) {
            if ($Answer -eq 'timeout') {
                # The error Invoke-CIPPRestMethod raises on a timeout: the URL is in the message and is the target object.
                $Called = [uri]($Redirect ?? $Url)
                $Answer = [System.Management.Automation.ErrorRecord]::new([System.TimeoutException]::new("The request to '$Called' timed out after 100s."), 'RequestTimeout', 'OperationTimeout', $Called)
            }
            $script:Statuses.Enqueue($Answer)
        }
        $script:Logged = [System.Collections.Generic.List[string]]::new()
        Mock Write-LogMessage { $script:Logged.Add("$message $($LogData | ConvertTo-Json -Depth 5)") }

        $Result = Send-CIPPAlert -Type 'webhook' -Title 'T' -JSONContent '{"a":1}' -TenantFilter 'contoso.onmicrosoft.com' -InformationVariable Info 6>$null

        $script:Sent[0].Uri | Should -Be $Url
        $script:Sent.Count | Should -Be $Sends
        $script:Logged.Count | Should -BeGreaterThan 0
        $script:Logged[-1] | Should -Match '"WebhookUrl":\s*"8\.8\.8\.8"'
        # The tail too: PowerShell shortens the error target by cutting out the middle.
        "$Result $($script:Logged) $Info" | Should -Not -Match 'services|moved|0123456789'
        $Result | Should -Match '8\.8\.8\.8|1\.1\.1\.1'
    }

    It 'names only the host in the verbose stream' {
        $script:Config = [pscustomobject]@{ webhook = 'https://8.8.8.8/services/placeholder-secret-path' }
        $Output = Send-CIPPAlert -Type 'webhook' -Title 'T' -JSONContent '{"a":1}' -TenantFilter 'contoso.onmicrosoft.com' -Verbose 4>&1 | Out-String
        $Output | Should -Match 'Sending webhook'
        $Output | Should -Not -Match 'placeholder-secret-path'
    }

    It 'logs the host of the alternate webhook when that is the one refused' {
        Mock Write-LogMessage { $script:LoggedHost = $LogData.WebhookUrl }
        $null = Send-CIPPAlert -Type 'webhook' -Title 'T' -JSONContent '{"a":1}' -TenantFilter 'contoso.onmicrosoft.com' -altWebhook 'https://10.0.0.5/hook'
        $script:LoggedHost | Should -Be '10.0.0.5'
    }

    It 'does not retry a response without a status code' {
        $script:Statuses.Enqueue($null)
        $null = Send-CIPPAlert -Type 'webhook' -Title 'T' -JSONContent '{"a":1}' -TenantFilter 'contoso.onmicrosoft.com'
        $script:Sent.Count | Should -Be 1
    }
}

