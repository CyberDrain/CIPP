BeforeAll {
    $BackendRoot = Split-Path -Parent (Split-Path -Parent (Split-Path -Parent $PSCommandPath))
    $script:OriginalRoot = $env:CIPPRootPath
    $env:CIPPRootPath = $BackendRoot
    $script:Rules = Get-Content -Raw (Join-Path $BackendRoot 'Config/AccountMonitorRules.json') | ConvertFrom-Json
    . (Join-Path $BackendRoot 'Modules/CIPPCore/Public/AccountMonitor/Send-CIPPAccountMonitorAlert.ps1')
    . (Join-Path $BackendRoot 'Modules/CIPPCore/Public/New-CIPPAlertTemplate.ps1')

    function Get-CIPPTable { param($TableName) @{ Name = $TableName } }
    function Get-CIPPAzDataTableEntity { param($Name, $Filter) }
    function Get-CIPPMicrosoftFirstPartyApp { param($AppId) }
    function ConvertTo-PSAHtml { param($Html) $Html }
    function Send-CIPPAlert { param($Type, $Title, $HTMLContent, $JSONContent, $TenantFilter, $APIName, $Severity, $AffectedUser, $SchemaSource, $InvokingCommand, [switch]$UseStandardizedSchema) }
    function Write-LogMessage { param($API, $tenant, $message, $LogData, $sev) }
    function Get-CippException { param($Exception) [pscustomobject]@{ NormalizedError = $Exception.Exception.Message } }

    $script:Detection = {
        @{
            UserPrincipalName = 'adele@contoso.com'; UserId = 'u1'; Level = 'High'; Score = 9; CaseId = 'case-1'
            Rules             = '[{"Rule":"SessionReuse","Weight":5,"Count":2,"Learning":false},{"Rule":"MailboxChangeAfterFlaggedSignIn","Weight":4,"Count":1,"Learning":false},{"Rule":"MailboxChange","Weight":0,"Count":1,"Learning":true}]'
            Remediation       = '[{"Action":"RevokeSessions","Target":"adele@contoso.com","state":"success","resultText":"Revoked sessions"}]'
        }
    }
}

AfterAll {
    $env:CIPPRootPath = $script:OriginalRoot
}

Describe 'Send-CIPPAccountMonitorAlert' {
    BeforeEach {
        $script:Sent = @{}
        $script:Integration = $true
        Mock Get-CIPPAzDataTableEntity {
            if ($Name -eq 'SchedulerConfig') { @{ sendtoIntegration = $script:Integration } } else { [pscustomobject]@{ Value = 'cipp.contoso.com' } }
        }
        Mock Send-CIPPAlert { $script:Sent[$Type] = @{ Title = $Title; Html = $HTMLContent; Json = $JSONContent; Severity = $Severity; AffectedUser = $AffectedUser } }
        Mock Write-LogMessage { }
    }

    It 'sends the email, the PSA ticket with the level as severity, and the webhook' {
        Send-CIPPAccountMonitorAlert -TenantFilter 'contoso.com' -Detection (& $script:Detection) -Labels $script:Rules.labels

        @($script:Sent.Keys | Sort-Object) | Should -Be @('email', 'psa', 'webhook')
        $script:Sent.email.Title | Should -Be 'contoso.com - Account Monitoring flagged adele@contoso.com'
        $script:Sent.psa.Severity | Should -Be 'High'
        $script:Sent.psa.AffectedUser.UPN | Should -Be 'adele@contoso.com'
        $Payload = $script:Sent.webhook.Json | ConvertFrom-Json
        $Payload.Level | Should -Be 'High'
        $Payload.CaseId | Should -Be 'case-1'
        @($Payload.Rules.Rule) | Should -Be @('SessionReuse', 'MailboxChangeAfterFlaggedSignIn')
        $Payload.Remediation[0].Action | Should -Be 'RevokeSessions'
    }

    It 'says what was found in plain words, what CIPP did, and that nobody reviews it' {
        Send-CIPPAccountMonitorAlert -TenantFilter 'contoso.com' -Detection (& $script:Detection) -Labels $script:Rules.labels
        $Html = $script:Sent.email.Html

        $Html | Should -Match ([regex]::Escape($script:Rules.labels.SessionReuse))
        $Html | Should -Not -Match 'SessionReuse|ITDR|Threat Detection'
        $Html | Should -Match 'Revoked sessions'
        $Html | Should -Match 'Nobody at CyberDrain reviews flagged accounts'
        $Html | Should -Match 'Severity: <strong>High</strong>'
        $Html | Should -Match 'bec/case\?userId=u1&caseId=case-1&tenantFilter=contoso.com'
    }

    It 'says no action was taken and links to BEC when there is no case' {
        $Detection = & $script:Detection
        $Detection.CaseId = ''
        $Detection.Remediation = ''
        Send-CIPPAccountMonitorAlert -TenantFilter 'contoso.com' -Detection $Detection -Labels $script:Rules.labels

        $script:Sent.email.Html | Should -Match 'CIPP took no action on the account'
        $script:Sent.email.Html | Should -Match 'https://cipp.contoso.com/identity/administration/bec"'
    }

    It 'leaves the PSA out when alerts are not sent to the integration' {
        $script:Integration = $false
        Send-CIPPAccountMonitorAlert -TenantFilter 'contoso.com' -Detection (& $script:Detection) -Labels $script:Rules.labels

        @($script:Sent.Keys | Sort-Object) | Should -Be @('email', 'webhook')
    }

    It 'logs a failed send instead of failing the poll' {
        Mock Send-CIPPAlert { throw 'mail unavailable' }
        { Send-CIPPAccountMonitorAlert -TenantFilter 'contoso.com' -Detection (& $script:Detection) -Labels $script:Rules.labels } | Should -Not -Throw

        Should -Invoke Write-LogMessage -Times 1 -Exactly -ParameterFilter { $sev -eq 'Error' }
    }

    It 'has a label for every rule that has a weight' {
        $Rules = $script:Rules
        foreach ($Rule in $Rules.weights.PSObject.Properties.Name) { $Rules.labels.$Rule | Should -Not -BeNullOrEmpty -Because "$Rule is shown in alerts" }
    }
}
