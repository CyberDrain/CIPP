# Anonymous callers can have a validation token echoed back on the CIPP origin, so only plain tokens are returned.

BeforeAll {
    $RepoRoot = Split-Path -Parent (Split-Path -Parent (Split-Path -Parent $PSCommandPath))

    $EndpointPath = Join-Path $RepoRoot 'Modules/CIPPHTTP/Public/Entrypoints/HTTP Functions/Tenant/Administration/Alerts/Invoke-PublicWebhooks.ps1'
    $ResponseStub = 'class HttpResponseContext { [int]$StatusCode; [object]$Body; [object]$ContentType }'
    . ([ScriptBlock]::Create("using namespace System.Net`n$ResponseStub`n" + (Get-Content -LiteralPath $EndpointPath -Raw)))

    function New-Request {
        param([hashtable]$Query = @{}, $Body)
        [pscustomobject]@{
            Params  = @{ CIPPEndpoint = 'PublicWebhooks' }
            Headers = @{ 'x-ms-original-url' = 'https://cipp.example.com/API/PublicWebhooks' }
            Query   = [pscustomobject]$Query
            Body    = $Body
        }
    }
}

Describe 'PublicWebhooks validation token' {
    It 'echoes a Graph validation token as plain text' {
        $Token = 'Validation: Testing client application reachability for subscription Request-Id: 3b3f9821-ce3f-23d9-879b-00a23f3ebe11'
        $Response = Invoke-PublicWebhooks -Request (New-Request -Query @{ validationToken = $Token })
        $Response.StatusCode | Should -Be 200
        $Response.Body | Should -BeExactly $Token
        $Response.ContentType | Should -Be 'text/plain'
    }

    It 'echoes a validationCode sent in the body' {
        $Response = Invoke-PublicWebhooks -Request (New-Request -Body ([pscustomobject]@{ validationCode = 'abc123XYZ' }))
        $Response.StatusCode | Should -Be 200
        $Response.Body | Should -BeExactly 'abc123XYZ'
    }

    It 'refuses a token that could read as markup or is oversized' -ForEach @(
        @{ Token = '<h1>Session expired</h1><script>alert(1)</script>' }
        @{ Token = 'a' * 1025 }
    ) {
        $Response = Invoke-PublicWebhooks -Request (New-Request -Query @{ validationToken = $Token })
        $Response.StatusCode | Should -Be 400
        $Response.Body | Should -Not -Match '<'
    }
}
