# Removing a Defender web content filtering policy: the whole policy goes back, and the answer is what a second
# read shows.

BeforeAll {
    . (Join-Path (Split-Path -Parent (Split-Path -Parent $PSCommandPath)) 'Fixtures/DefenderWebFiltering/Portal.ps1')

    class HttpResponseContext {
        [int]$StatusCode
        [object]$Body
    }
    $script:EndpointPath = Join-Path $script:RepoRoot 'Modules/CIPPHTTP/Public/Entrypoints/HTTP Functions/Security/Defender/Invoke-RemoveDefenderWebFilteringPolicy.ps1'
    . ([ScriptBlock]::Create("using namespace System.Net`n" + (Get-Content -LiteralPath $script:EndpointPath -Raw)))

    function New-Request ([hashtable]$Body) {
        [pscustomobject]@{ Params = @{ CIPPEndpoint = 'RemoveDefenderWebFilteringPolicy' }; Headers = @{ 'x-ms-client-principal-name' = 'tech@msp.example' }; Body = [pscustomobject]$Body }
    }
    function Get-Sent ([string]$Method) { @($script:Portal.Requests.Where({ $_.Method -eq $Method -and $_.Path -like '*webcategory*' })) }
}

Describe 'Invoke-RemoveDefenderWebFilteringPolicy' {
    BeforeEach {
        Reset-FakePortal
        Mock Invoke-CIPPRestMethod { Invoke-FakePortal -Uri $Uri -Method $Method -Body $Body }
        Mock New-CIPPDbRequest { Get-FakeRow $TenantFilter }
        Mock Add-CIPPDbItem { Set-FakeRow $TenantFilter $InputObject[0] }
        Mock Test-Connection { $true }
        Mock Start-Sleep { Invoke-FakeSleep $Seconds }
        Mock Write-LogMessage {}
    }

    It 'waits while Defender still lists the removed policy' {
        Add-FakePolicy list_all28
        $script:Portal.Lag = 5

        $Response = Invoke-RemoveDefenderWebFilteringPolicy -Request (New-Request @{ tenantFilter = 'contoso.com'; PolicyName = 'CIPPDef all28' })

        $Response.StatusCode | Should -Be 200
        $Response.Body.Results | Should -BeLike 'Removed*'
        Get-Sent 'DELETE' | Should -HaveCount 1
        @((Get-FakeRow 'contoso.com').policies) | Should -HaveCount 0
    }

    It 'declares Security.Defender.ReadWrite' {
        $Source = Get-Content -LiteralPath $script:EndpointPath -Raw
        $Source -match '\.ROLE\s*\r?\n\s*(\S+)' | Should -BeTrue
        $Matches[1] | Should -Be 'Security.Defender.ReadWrite'
    }

    It 'returns 400 without calling Defender when <Case>' -ForEach @(
        @{ Case = 'tenantFilter is missing'; Body = @{ PolicyName = 'x' } }
        @{ Case = 'tenantFilter is AllTenants'; Body = @{ tenantFilter = 'AllTenants'; PolicyName = 'x' } }
        @{ Case = 'the name is missing'; Body = @{ tenantFilter = 'contoso.com' } }
        @{ Case = 'the name is a list'; Body = @{ tenantFilter = 'contoso.com'; PolicyName = @('a', 'b') } }
    ) {
        (Invoke-RemoveDefenderWebFilteringPolicy -Request (New-Request $Body)).StatusCode | Should -Be 400
        @($script:Portal.Requests) | Should -HaveCount 0
    }

    It 'deletes with the whole policy it read, reads again and reports it removed' {
        # The policy the probe deleted, as Defender listed it then
        Add-FakePolicy delete_all28

        $Response = Invoke-RemoveDefenderWebFilteringPolicy -Request (New-Request @{ tenantFilter = 'contoso.com'; PolicyName = 'CIPPDef all28' })

        $Response.StatusCode | Should -Be 200
        $Response.Body.Results | Should -Be "Removed the Defender web content filtering policy 'CIPPDef all28' from contoso.com."
        $Delete = Get-Sent DELETE
        $Delete | Should -HaveCount 1
        $Delete[0].Path | Should -Be '/api/cloud/portal/webcategory/policies'
        $Delete[0].Host | Should -BeLike '*-prd-eus3.*'
        # The body of the delete the probe proved
        ($Delete[0].Body | ConvertFrom-Json | ConvertTo-Json -Compress -Depth 5) | Should -Be ($script:Wire.delete_all28 | ConvertFrom-Json | ConvertTo-Json -Compress -Depth 5)
        @((Get-Sent GET).Where({ $_.Host -like '*-prd-eus3.*' })) | Should -HaveCount 2
        $script:Portal.Policies | Should -HaveCount 0
        Should -Invoke Write-LogMessage -Times 1 -Exactly -ParameterFilter { $sev -eq 'Info' -and $tenant -eq 'contoso.com' -and $headers }
    }

    It 'updates the stored copy, so the baseline sees the removal at once' {
        Add-FakePolicy list_two
        Set-FakeRow 'contoso.com' ([pscustomobject]@{ status = 'ok'; portalHost = 'mde-rsp-apiportal-prd-eus3.securitycenter.windows.com'; policies = @($script:Wire.list_two | ConvertFrom-Json) })

        $null = Invoke-RemoveDefenderWebFilteringPolicy -Request (New-Request @{ tenantFilter = 'contoso.com'; PolicyName = 'CIPPDef helper 1' })

        (Get-FakeRow 'contoso.com').policies.PolicyName | Should -Be 'CIPPDef helper 2'
        (Get-FakeRow 'contoso.com').defenderForBusiness | Should -BeTrue
    }

    It 'sends a percent sign in a name as it is, not as a variable' {
        Add-FakePolicy list_all28 @{ PolicyName = 'Block %tenantid% list' }

        (Invoke-RemoveDefenderWebFilteringPolicy -Request (New-Request @{ tenantFilter = 'contoso.com'; PolicyName = 'Block %tenantid% list' })).StatusCode | Should -Be 200

        $script:Portal.Policies | Should -HaveCount 0
    }

    It 'matches the name with its letter case, so another policy stays' {
        Add-FakePolicy list_all28

        $Response = Invoke-RemoveDefenderWebFilteringPolicy -Request (New-Request @{ tenantFilter = 'contoso.com'; PolicyName = 'cippdef all28' })

        $Response.StatusCode | Should -Be 200
        $Response.Body.Results | Should -BeLike '*is not on contoso.com any more*'
        @(Get-Sent DELETE) | Should -HaveCount 0
        $script:Portal.Policies | Should -HaveCount 1
    }

    It 'does not delete a different policy when the requested name differs by a zero-width space' {
        Add-FakePolicy list_all28 @{ PolicyName = "Block list`u{200B}" }

        $Response = Invoke-RemoveDefenderWebFilteringPolicy -Request (New-Request @{ tenantFilter = 'contoso.com'; PolicyName = 'Block list' })

        $Response.StatusCode | Should -Be 200
        @(Get-Sent DELETE) | Should -HaveCount 0
        $script:Portal.Policies | Should -HaveCount 1
    }

    It 'counts a name that went away between the read and the delete as removed' {
        Add-FakePolicy list_all28
        Mock Invoke-CIPPRestMethod -ParameterFilter { $Method -eq 'DELETE' } {
            $script:Portal.Policies.Clear()
            throw (New-FakeHttpError 403 $script:Wire.delete_missing $Uri)
        }

        $Response = Invoke-RemoveDefenderWebFilteringPolicy -Request (New-Request @{ tenantFilter = 'contoso.com'; PolicyName = 'CIPPDef all28' })

        $Response.StatusCode | Should -Be 200
    }

    It 'reports a policy that is still listed, and what Defender answered' {
        Add-FakePolicy list_all28
        $script:Portal.Refuse['DELETE'] = @{ Status = 403; Content = $script:Wire.delete_missing }

        $Response = Invoke-RemoveDefenderWebFilteringPolicy -Request (New-Request @{ tenantFilter = 'contoso.com'; PolicyName = 'CIPPDef all28' })

        $Response.StatusCode | Should -Be 500
        $Response.Body.Results | Should -BeLike "*still lists the policy 'CIPPDef all28'*answered Forbidden*"
        Should -Invoke Write-LogMessage -Times 1 -Exactly -ParameterFilter { $sev -eq 'Error' }
        Should -Invoke Add-CIPPDbItem -Times 0 -Exactly
    }

    It 'does not take an accepted delete for a removal' {
        Add-FakePolicy list_all28
        Mock Invoke-CIPPRestMethod -ParameterFilter { $Method -eq 'DELETE' } {}

        $Response = Invoke-RemoveDefenderWebFilteringPolicy -Request (New-Request @{ tenantFilter = 'contoso.com'; PolicyName = 'CIPPDef all28' })

        $Response.StatusCode | Should -Be 500
        $Response.Body.Results | Should -BeLike '*still lists the policy*'
    }

    It 'returns 500 without deleting when the policies cannot be read' {
        $script:Portal.Hosts = @()

        $Response = Invoke-RemoveDefenderWebFilteringPolicy -Request (New-Request @{ tenantFilter = 'contoso.com'; PolicyName = 'x' })

        $Response.StatusCode | Should -Be 500
        @(Get-Sent DELETE) | Should -HaveCount 0
    }
}
