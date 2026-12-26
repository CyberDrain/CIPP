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

    $script:EndpointPath = Join-Path $RepoRoot 'Modules/CIPPHTTP/Public/Entrypoints/HTTP Functions/Security/Defender/Invoke-ExecDefenderDetectionRule.ps1'
    . ([ScriptBlock]::Create("using namespace System.Net`n" + (Get-Content -LiteralPath $script:EndpointPath -Raw)))

    function New-Request ([hashtable]$Body) {
        $Json = $Body | ConvertTo-Json -Depth 5 | ConvertFrom-Json
        [pscustomobject]@{ Params = @{ CIPPEndpoint = 'ExecDefenderDetectionRule' }; Headers = @{ 'x-ms-client-principal-name' = 'tech@msp.example' }; Body = $Json }
    }
    function New-Answer ($Id, $Status, $Message) {
        [pscustomobject]@{ id = "$Id"; status = $Status; body = if ($Message) { [pscustomobject]@{ error = [pscustomobject]@{ message = $Message } } } }
    }
}

Describe 'Invoke-ExecDefenderDetectionRule' {
    BeforeEach {
        $script:Sent = $null
        Mock Write-LogMessage {}
        Mock New-GraphBulkRequest {
            $script:Sent = @($Requests)
            foreach ($Item in $Requests) { New-Answer $Item.id 200 }
        }
    }

    It 'declares Security.Defender.ReadWrite' {
        $Source = Get-Content -LiteralPath $script:EndpointPath -Raw
        $Source -match '\.ROLE\s*\r?\n\s*(\S+)' | Should -BeTrue
        $Matches[1] | Should -Be 'Security.Defender.ReadWrite'
    }

    It 'patches nothing but the status, with the app token, when switching <Status>' -ForEach @(
        @{ Status = 'enabled'; Word = 'Switched on' }
        @{ Status = 'disabled'; Word = 'Switched off' }
    ) {
        $Response = Invoke-ExecDefenderDetectionRule -Request (New-Request @{ tenantFilter = 'contoso.com'; Status = $Status; Rules = @(@{ id = 'cipp-1'; name = 'One' }, @{ id = '7506'; name = 'Two' }, @{ id = 'cipp-1'; name = 'One again' }) })
        $Response.StatusCode | Should -Be 200
        $Response.Body.Results.resultText | Should -Be @("$Word One in contoso.com.", "$Word Two in contoso.com.")
        $Response.Body.Results.state | Should -Be @('success', 'success')
        Should -Invoke New-GraphBulkRequest -Times 1 -Exactly -ParameterFilter { $tenantid -ceq 'contoso.com' -and $asapp -eq $true -and $Version -eq 'v1.0' }
        $script:Sent.method | Should -Be @('PATCH', 'PATCH')
        $script:Sent.url | Should -BeExactly @('security/rules/detectionRules/cipp-1', 'security/rules/detectionRules/7506')
        foreach ($Item in $script:Sent) { $Item.body | ConvertTo-Json -Compress | Should -BeExactly "{`"status`":`"$Status`"}" }
        Should -Invoke Write-LogMessage -Times 2 -Exactly -ParameterFilter { $sev -eq 'Info' -and $tenant -eq 'contoso.com' -and $API -eq 'ExecDefenderDetectionRule' -and $headers }
    }

    It 'returns 400 without calling Microsoft when <Case>' -ForEach @(
        @{ Case = 'tenantFilter is missing'; Body = @{ Status = 'enabled'; Rules = @(@{ id = 'a' }) } }
        @{ Case = 'tenantFilter is AllTenants'; Body = @{ tenantFilter = 'AllTenants'; Status = 'enabled'; Rules = @(@{ id = 'a' }) } }
        @{ Case = 'tenantFilter is a list'; Body = @{ tenantFilter = @('a.com', 'b.com'); Status = 'enabled'; Rules = @(@{ id = 'a' }) } }
        @{ Case = 'Status is missing'; Body = @{ tenantFilter = 'a.com'; Rules = @(@{ id = 'a' }) } }
        @{ Case = 'Status is autoDisabled'; Body = @{ tenantFilter = 'a.com'; Status = 'autoDisabled'; Rules = @(@{ id = 'a' }) } }
        @{ Case = 'Status is a list'; Body = @{ tenantFilter = 'a.com'; Status = @('enabled', 'disabled'); Rules = @(@{ id = 'a' }) } }
        @{ Case = 'Rules is missing'; Body = @{ tenantFilter = 'a.com'; Status = 'enabled' } }
        @{ Case = 'there are no rules'; Body = @{ tenantFilter = 'a.com'; Status = 'enabled'; Rules = @() } }
        @{ Case = 'a rule has no id'; Body = @{ tenantFilter = 'a.com'; Status = 'enabled'; Rules = @(@{ name = 'x' }) } }
        @{ Case = 'an id carries a path'; Body = @{ tenantFilter = 'a.com'; Status = 'enabled'; Rules = @(@{ id = 'a/../b' }) } }
        @{ Case = 'an id carries a backslash'; Body = @{ tenantFilter = 'a.com'; Status = 'enabled'; Rules = @(@{ id = 'a\b' }) } }
        @{ Case = 'an id is two dots'; Body = @{ tenantFilter = 'a.com'; Status = 'enabled'; Rules = @(@{ id = '..' }) } }
        @{ Case = 'an id carries a query'; Body = @{ tenantFilter = 'a.com'; Status = 'enabled'; Rules = @(@{ id = 'a?b' }) } }
        @{ Case = 'an id starts with a digit and is not a number'; Body = @{ tenantFilter = 'a.com'; Status = 'enabled'; Rules = @(@{ id = '7a' }) } }
        @{ Case = 'an id is longer than 100 characters'; Body = @{ tenantFilter = 'a.com'; Status = 'enabled'; Rules = @(@{ id = 'a' * 101 }) } }
        @{ Case = 'there are more than 100 rules'; Body = @{ tenantFilter = 'a.com'; Status = 'enabled'; Rules = @(1..101 | ForEach-Object { @{ id = "$_" } }) } }
    ) {
        $Response = Invoke-ExecDefenderDetectionRule -Request (New-Request $Body)
        $Response.StatusCode | Should -Be 400
        Should -Invoke New-GraphBulkRequest -Times 0 -Exactly
    }

    It 'reports each rule on its own and returns 207 when some fail' {
        Mock New-GraphBulkRequest {
            New-Answer 2 403 'Missing application roles. API required roles: CustomDetection.ReadWrite.All,CustomDetection.Read.All'
            New-Answer 0 200
            New-Answer 1 400 'The DisplayName field is required.'
            New-Answer 3 400 'The query contains syntax errors: Missing expression.'
        }
        $Response = Invoke-ExecDefenderDetectionRule -Request (New-Request @{ tenantFilter = 'contoso.com'; Status = 'enabled'; Rules = @(@{ id = 'a'; name = 'A' }, @{ id = 'b'; name = 'B' }, @{ id = 'c'; name = 'C' }, @{ id = 'd' }, @{ id = 'e'; name = 'E' }) })
        $Response.StatusCode | Should -Be 207
        $Response.Body.Results.state | Should -Be @('success', 'error', 'error', 'error', 'error')
        $Response.Body.Results.resultText | Should -Be @(
            'Switched on A in contoso.com.'
            'B no longer exists in contoso.com.'
            "Could not switch on C in contoso.com: CIPP can't manage this tenant's custom detections yet. Refresh the tenant's permissions (CPV), then try again. A new permission can take up to an hour to work."
            'Could not switch on d in contoso.com: The query contains syntax errors: Missing expression.'
            'Could not switch on E in contoso.com: Microsoft did not answer. Refresh the list to see whether it changed.'
        )
        Should -Invoke Write-LogMessage -Times 1 -Exactly -ParameterFilter { $sev -eq 'Info' }
        Should -Invoke Write-LogMessage -Times 1 -Exactly -ParameterFilter { $sev -eq 'Warning' -and $message -like 'B no longer exists*(rule id b)' }
        # Microsoft refusing a broken query must not raise an error notification
        Should -Invoke Write-LogMessage -Times 1 -Exactly -ParameterFilter { $sev -eq 'Warning' -and $message -like '*syntax errors*(rule id d)' }
        Should -Invoke Write-LogMessage -Times 2 -Exactly -ParameterFilter { $sev -eq 'Error' }
    }

    It 'returns 500 when every rule fails' {
        Mock New-GraphBulkRequest { New-Answer 0 429 'Too many requests' }
        $Response = Invoke-ExecDefenderDetectionRule -Request (New-Request @{ tenantFilter = 'contoso.com'; Status = 'disabled'; Rules = @(@{ id = 'a'; name = 'A' }) })
        $Response.StatusCode | Should -Be 500
        $Response.Body.Results.resultText | Should -Be 'Could not switch off A in contoso.com: Too many requests'
    }

    It 'returns 500 with a way forward when the request never reaches Microsoft' {
        Mock New-GraphBulkRequest { throw 'Token request failed.' }
        $Response = Invoke-ExecDefenderDetectionRule -Request (New-Request @{ tenantFilter = 'contoso.com'; Status = 'enabled'; Rules = @(@{ id = 'a' }, @{ id = 'b' }) })
        $Response.StatusCode | Should -Be 500
        $Response.Body.Results | Should -BeLike 'Failed to switch on custom detections in contoso.com: Token request failed.*Refresh the list*'
        Should -Invoke Write-LogMessage -Times 1 -Exactly -ParameterFilter { $sev -eq 'Error' -and $message -like '*(rule ids a, b)' }
    }
}
