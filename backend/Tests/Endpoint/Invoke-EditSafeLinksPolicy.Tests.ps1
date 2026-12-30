# Pester tests for Invoke-EditSafeLinksPolicy.
# The edit form always sends its list fields, empty ones included; the row actions leave them out.

BeforeAll {
    $RepoRoot = Split-Path -Parent (Split-Path -Parent (Split-Path -Parent $PSCommandPath))
    $FunctionPath = Join-Path $RepoRoot 'Modules/CIPPHTTP/Public/Entrypoints/HTTP Functions/Security/Safe-Links-Policy/Invoke-EditSafeLinksPolicy.ps1'

    class HttpResponseContext {
        [object]$StatusCode
        [object]$Body
    }
    $Accelerators = [PSObject].Assembly.GetType('System.Management.Automation.TypeAccelerators')
    if (-not ('HttpStatusCode' -as [type])) { $Accelerators::Add('HttpStatusCode', [System.Net.HttpStatusCode]) }

    function New-ExoRequest { param($tenantid, $cmdlet, $cmdParams, $useSystemMailbox) }
    function Write-LogMessage { param($headers, $API, $tenant, $message, $Sev, $LogData) }
    function Get-CippException { param($Exception) @{ NormalizedError = "$Exception" } }

    . $FunctionPath

    function Invoke-Edit {
        param([string]$Fields)
        $script:Calls = @{}
        $Body = "{`"tenantFilter`":`"contoso.com`",`"PolicyName`":`"Sales`",`"RuleName`":`"Sales_Rule`",$Fields}" | ConvertFrom-Json
        Invoke-EditSafeLinksPolicy -Request ([pscustomobject]@{ Query = @{}; Body = $Body; Headers = @{}; Params = @{ CIPPEndpoint = 'EditSafeLinksPolicy' } })
    }
}

Describe 'Invoke-EditSafeLinksPolicy' {
    BeforeEach {
        Mock Write-LogMessage { }
        Mock New-ExoRequest { $script:Calls[$cmdlet] = $cmdParams }
    }

    It 'clears the allowed URLs when an empty list is sent' {
        $null = Invoke-Edit '"DoNotRewriteUrls":[]'
        # Exchange accepts an empty array for this parameter and then ignores it
        $Sent = $script:Calls['Set-SafeLinksPolicy'].DoNotRewriteUrls
        $Sent | Should -BeOfType [hashtable]
        $Sent.Keys | Should -Be '@odata.type'
        $Sent.'@odata.type' | Should -Be '#Exchange.GenericHashTable'
    }

    It 'sends the allowed URLs that remain as a list' {
        $null = Invoke-Edit '"DoNotRewriteUrls":["example.com"]'
        , $script:Calls['Set-SafeLinksPolicy'].DoNotRewriteUrls | Should -BeOfType [array]
        $script:Calls['Set-SafeLinksPolicy'].DoNotRewriteUrls | Should -Be 'example.com'
    }

    It 'clears <Field> when an empty list is sent' -ForEach @(
        @{ Field = 'SentTo'; Other = ',"RecipientDomainIs":["contoso.com"]' }
        @{ Field = 'SentToMemberOf'; Other = ',"RecipientDomainIs":["contoso.com"]' }
        @{ Field = 'RecipientDomainIs'; Other = ',"SentTo":["a@contoso.com"]' }
        @{ Field = 'ExceptIfSentTo'; Other = '' }
        @{ Field = 'ExceptIfSentToMemberOf'; Other = '' }
        @{ Field = 'ExceptIfRecipientDomainIs'; Other = '' }
    ) {
        $null = Invoke-Edit "`"$Field`":[]$Other"
        $script:Calls['Set-SafeLinksRule'].ContainsKey($Field) | Should -BeTrue
        , $script:Calls['Set-SafeLinksRule'].$Field | Should -BeOfType [array]
        $script:Calls['Set-SafeLinksRule'].$Field.Count | Should -Be 0
    }

    # One emptied field may be the only condition the rule has
    It 'refuses to empty recipient conditions without naming one that remains: <_>' -ForEach @(
        '"SentTo":[],"SentToMemberOf":[],"RecipientDomainIs":[]', '"SentTo":[]', '"SentToMemberOf":[]', '"RecipientDomainIs":[]'
    ) {
        $Response = Invoke-Edit "`"TrackClicks`":true,$_"
        $Response.StatusCode | Should -Be 400
        $script:Calls.Count | Should -Be 0
    }

    It 'leaves lists that were not sent unchanged' {
        $null = Invoke-Edit '"Priority":3,"TrackClicks":true'
        ($script:Calls['Set-SafeLinksRule'].Keys | Sort-Object) -join ',' | Should -Be 'Identity,Priority'
        ($script:Calls['Set-SafeLinksPolicy'].Keys | Sort-Object) -join ',' | Should -Be 'Identity,TrackClicks'
    }

    It 'only switches the rule when only the state is sent' {
        $null = Invoke-Edit '"State":false'
        $script:Calls.Keys | Should -Be 'Disable-SafeLinksRule'
        $script:Calls['Disable-SafeLinksRule'].Identity | Should -Be 'Sales_Rule'
    }

    # Exchange and ListSafeLinksPolicy give the state as text
    It 'reads the state <State> as <Cmdlet>' -ForEach @(
        @{ State = '"Disabled"'; Cmdlet = 'Disable-SafeLinksRule' }
        @{ State = '"false"'; Cmdlet = 'Disable-SafeLinksRule' }
        @{ State = '"Enabled"'; Cmdlet = 'Enable-SafeLinksRule' }
        @{ State = '"true"'; Cmdlet = 'Enable-SafeLinksRule' }
        @{ State = 'true'; Cmdlet = 'Enable-SafeLinksRule' }
    ) {
        $null = Invoke-Edit "`"State`":$State"
        $script:Calls.Keys | Should -Be $Cmdlet
    }

    It 'sends the values of picked options' {
        $null = Invoke-Edit '"ExceptIfSentTo":[{"label":"A","value":"a@contoso.com"},"b@contoso.com"]'
        $script:Calls['Set-SafeLinksRule'].ExceptIfSentTo -join ',' | Should -Be 'a@contoso.com,b@contoso.com'
    }
}
