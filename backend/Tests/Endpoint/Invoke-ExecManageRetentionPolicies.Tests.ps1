BeforeAll {
    $RepoRoot = Split-Path -Parent (Split-Path -Parent (Split-Path -Parent $PSCommandPath))
    class HttpResponseContext {
        [int]$StatusCode
        [object]$Body
    }
    function Write-LogMessage { param($headers, $API, $tenant, $message, $Sev, $LogData) }
    function Get-NormalizedError { param($Message) $Message }
    function New-ExoRequest { param($tenantid, $cmdlet, $cmdParams) }
    . (Join-Path $RepoRoot 'Modules/CIPPCore/Public/Get-CippBulkStatusCode.ps1')

    $EndpointPath = Join-Path $RepoRoot 'Modules/CIPPHTTP/Public/Entrypoints/HTTP Functions/Email-Exchange/Administration/Mailbox Retention/Invoke-ExecManageRetentionPolicies.ps1'
    . ([ScriptBlock]::Create("using namespace System.Net`n" + (Get-Content -LiteralPath $EndpointPath -Raw)))

    # Sends one policy change and returns the parameters Set-RetentionPolicy received
    function Invoke-PolicyChange {
        param([string]$PolicyJson)
        $script:SetParams = $null
        $Request = [pscustomobject]@{
            Params  = @{ CIPPEndpoint = 'ExecManageRetentionPolicies' }
            Headers = @{}
            Query   = @{}
            Body    = "{`"tenantFilter`":`"contoso.com`",`"ModifyPolicies`":[$PolicyJson]}" | ConvertFrom-Json
        }
        $script:Response = Invoke-ExecManageRetentionPolicies -Request $Request -TriggerMetadata $null
        $script:SetParams
    }
}

Describe 'Invoke-ExecManageRetentionPolicies tag changes' {
    BeforeEach {
        Mock Write-LogMessage { }
        Mock New-ExoRequest {
            if ($cmdlet -eq 'Get-RetentionPolicy') { return [pscustomobject]@{ Name = 'Policy'; RetentionPolicyTagLinks = @('Tag 1', 'Tag 2') } }
            $script:SetParams = $cmdParams
        }
    }

    It 'sends an empty list when every tag was removed' {
        $Params = Invoke-PolicyChange '{"Identity":"Policy","RetentionPolicyTagLinks":[]}'
        $script:Response.StatusCode | Should -Be 200
        $Params.Keys | Should -Contain 'RetentionPolicyTagLinks'
        ConvertTo-Json -Compress -InputObject $Params.RetentionPolicyTagLinks | Should -Be '[]'
    }

    It 'leaves the tags alone when the request does not mention them' {
        $Params = Invoke-PolicyChange '{"Identity":"Policy","Name":"Renamed"}'
        $Params.Name | Should -Be 'Renamed'
        $Params.Keys | Should -Not -Contain 'RetentionPolicyTagLinks'
    }

    It 'applies <Name>' -ForEach @(
        @{ Name = 'added and removed tags in one request'; Json = '{"Identity":"Policy","AddTags":["Tag 3"],"RemoveTags":["Tag 1"]}'; Expected = '["Tag 2","Tag 3"]' }
        @{ Name = 'added tags without duplicating existing ones'; Json = '{"Identity":"Policy","AddTags":["tag 2","Tag 3"]}'; Expected = '["Tag 1","Tag 2","Tag 3"]' }
        @{ Name = 'removal of the last tags'; Json = '{"Identity":"Policy","RemoveTags":["Tag 1","Tag 2"]}'; Expected = '[]' }
    ) {
        $Params = Invoke-PolicyChange $Json
        ConvertTo-Json -Compress -InputObject $Params.RetentionPolicyTagLinks | Should -Be $Expected
    }
}
