BeforeAll {
    $RepoRoot = Split-Path -Parent (Split-Path -Parent (Split-Path -Parent $PSCommandPath))

    class HttpResponseContext {
        [int]$StatusCode
        [object]$Body
    }

    function New-GraphBulkRequest { param($tenantid, $Requests, $Version, $asapp) }
    function Write-LogMessage { param($headers, $API, $tenant, $message, $sev, $LogData) }
    function Get-CippException { param($Exception) [pscustomobject]@{ NormalizedError = $Exception.Exception.Message } }
    function Get-NormalizedError { param($message) $message }
    foreach ($Helper in 'Get-CippErrorStatusCode.ps1', 'Get-CippBulkStatusCode.ps1', 'Set-CIPPDefenderDetectionRule.ps1') {
        . (Join-Path $RepoRoot "Modules/CIPPCore/Public/$Helper")
    }

    $script:EndpointPath = Join-Path $RepoRoot 'Modules/CIPPHTTP/Public/Entrypoints/HTTP Functions/Security/Defender/Invoke-RemoveDefenderDetectionRule.ps1'
    . ([ScriptBlock]::Create("using namespace System.Net`n" + (Get-Content -LiteralPath $script:EndpointPath -Raw)))

    function New-Request ([hashtable]$Body) {
        $Json = $Body | ConvertTo-Json -Depth 5 | ConvertFrom-Json
        [pscustomobject]@{ Params = @{ CIPPEndpoint = 'RemoveDefenderDetectionRule' }; Headers = @{ 'x-ms-client-principal-name' = 'tech@msp.example' }; Body = $Json }
    }
    function New-Answer ($Id, $Status, $Message) {
        [pscustomobject]@{ id = "$Id"; status = $Status; body = if ($Message) { [pscustomobject]@{ error = [pscustomobject]@{ message = $Message } } } }
    }
}

Describe 'Invoke-RemoveDefenderDetectionRule' {
    BeforeEach {
        $script:Sent = $null
        Mock Write-LogMessage {}
        Mock New-GraphBulkRequest {
            $script:Sent = @($Requests)
            foreach ($Item in $Requests) { New-Answer $Item.id 204 }
        }
    }

    It 'declares Security.Defender.ReadWrite' {
        $Source = Get-Content -LiteralPath $script:EndpointPath -Raw
        $Source -match '\.ROLE\s*\r?\n\s*(\S+)' | Should -BeTrue
        $Matches[1] | Should -Be 'Security.Defender.ReadWrite'
    }

    It 'deletes each rule once, with no body, in that tenant' {
        $Response = Invoke-RemoveDefenderDetectionRule -Request (New-Request @{ tenantFilter = 'contoso.com'; Rules = @(@{ id = 'a'; name = 'A' }, @{ id = 'a' }, @{ id = 'b'; name = 'B' }) })
        $Response.StatusCode | Should -Be 200
        $Response.Body.Results.resultText | Should -Be @('Removed A from contoso.com.', 'Removed B from contoso.com.')
        Should -Invoke New-GraphBulkRequest -Times 1 -Exactly -ParameterFilter { $tenantid -ceq 'contoso.com' -and $asapp -eq $true -and $Version -eq 'v1.0' }
        $script:Sent.method | Should -Be @('DELETE', 'DELETE')
        $script:Sent.url | Should -Be @('security/rules/detectionRules/a', 'security/rules/detectionRules/b')
        $script:Sent.Where({ $_.ContainsKey('body') }) | Should -HaveCount 0
        Should -Invoke Write-LogMessage -Times 2 -Exactly -ParameterFilter { $sev -eq 'Info' -and $tenant -eq 'contoso.com' }
    }

    It 'counts a rule that is already gone as removed' {
        Mock New-GraphBulkRequest { New-Answer 0 404 'Resource not found' }
        $Response = Invoke-RemoveDefenderDetectionRule -Request (New-Request @{ tenantFilter = 'contoso.com'; Rules = @(@{ id = 'a'; name = 'A' }) })
        $Response.StatusCode | Should -Be 200
        $Response.Body.Results.resultText | Should -Be 'A was already removed from contoso.com.'
        $Response.Body.Results.state | Should -Be 'success'
    }

    It 'returns 400 without calling Microsoft when <Case>' -ForEach @(
        @{ Case = 'tenantFilter is AllTenants'; Body = @{ tenantFilter = 'AllTenants'; Rules = @(@{ id = 'a' }) } }
        @{ Case = 'there are no rules'; Body = @{ tenantFilter = 'a.com'; Rules = @() } }
        @{ Case = 'an id carries a path'; Body = @{ tenantFilter = 'a.com'; Rules = @(@{ id = '../x' }) } }
        @{ Case = 'an id is a single dot'; Body = @{ tenantFilter = 'a.com'; Rules = @(@{ id = '.' }) } }
        @{ Case = 'an id is a number'; Body = @{ tenantFilter = 'a.com'; Rules = @(@{ id = 5 }) } }
        @{ Case = 'there are more than 100 rules'; Body = @{ tenantFilter = 'a.com'; Rules = @(1..101 | ForEach-Object { @{ id = "$_" } }) } }
    ) {
        $Response = Invoke-RemoveDefenderDetectionRule -Request (New-Request $Body)
        $Response.StatusCode | Should -Be 400
        Should -Invoke New-GraphBulkRequest -Times 0 -Exactly
    }

    It 'returns 207 and names the rule that stays when one removal fails' {
        Mock New-GraphBulkRequest { New-Answer 0 204; New-Answer 1 500 'Service error' }
        $Response = Invoke-RemoveDefenderDetectionRule -Request (New-Request @{ tenantFilter = 'contoso.com'; Rules = @(@{ id = 'a'; name = 'A' }, @{ id = 'b'; name = 'B' }) })
        $Response.StatusCode | Should -Be 207
        $Response.Body.Results[1].resultText | Should -Be 'Could not remove B from contoso.com: Service error'
        Should -Invoke Write-LogMessage -Times 1 -Exactly -ParameterFilter { $sev -eq 'Error' }
    }

    It 'returns 500 with a way forward when the request never reaches Microsoft' {
        Mock New-GraphBulkRequest { throw 'Token request failed.' }
        $Response = Invoke-RemoveDefenderDetectionRule -Request (New-Request @{ tenantFilter = 'contoso.com'; Rules = @(@{ id = 'a' }) })
        $Response.StatusCode | Should -Be 500
        $Response.Body.Results | Should -BeLike 'Failed to remove custom detections from contoso.com: Token request failed.*Refresh the list to see which remain*'
    }
}
