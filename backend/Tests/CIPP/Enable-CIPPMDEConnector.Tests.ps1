# A tenant that never connected Defender to Intune has no connector object: Graph answers 404 and CIPP
# has to provision it. Any other failed read stays fatal.

BeforeAll {
    $RepoRoot = Split-Path -Parent (Split-Path -Parent (Split-Path -Parent $PSCommandPath))

    function New-GraphGetRequest { param($uri, $tenantid, $AsApp) }
    function New-GraphBulkRequest { param($tenantid, $Requests) }
    function New-GraphPOSTRequest { param($uri, $tenantid, $body, $type, $scope, $AsApp) }
    function Write-LogMessage { param($API, $tenant, $message, $Sev, $LogData) }
    function Get-CippException { param($Exception) @{ NormalizedError = "$($Exception.Exception.Message)" } }

    . (Join-Path $RepoRoot 'Modules/CIPPCore/Public/Get-CIPPMDEConnector.ps1')
    . (Join-Path $RepoRoot 'Modules/CIPPCore/Public/Enable-CIPPMDEConnector.ps1')

    $script:NotFound = @{ status = 404; body = @{ error = @{ code = 'ResourceNotFound'; message = 'An error has occurred' } } }
}

Describe 'Enable-CIPPMDEConnector' {
    BeforeEach {
        $script:Answers = [System.Collections.Generic.Queue[object]]::new()
        Mock New-GraphBulkRequest {
            $Answer = $script:Answers.Dequeue()
            [pscustomobject]@{ id = 'connector'; status = $Answer.status; body = [pscustomobject]$Answer.body }
        }
        # The connector read as it behaves through New-GraphGetRequest: only the message is thrown
        Mock New-GraphGetRequest {
            if ($uri -like '*mobileThreatDefenseConnectors*') { throw 'An error has occurred' }
            [pscustomobject]@{ countryLetterCode = 'US' }
        }
        Mock New-GraphPOSTRequest { }
        Mock Write-LogMessage { }
    }

    It 'provisions a tenant that has no connector and reports it connected' {
        $script:Answers.Enqueue($script:NotFound)
        $script:Answers.Enqueue(@{ status = 200; body = @{ partnerState = 'available' } })

        { $script:Status = Enable-CIPPMDEConnector -TenantFilter 'contoso.onmicrosoft.com' } | Should -Not -Throw

        $script:Status.Success | Should -BeTrue
        Should -Invoke New-GraphPOSTRequest -Times 1 -Exactly -ParameterFilter { $uri -like '*/onboarding/intune/provision' }
    }

    It 'does not provision when the connector read fails for another reason' {
        $script:Answers.Enqueue(@{ status = 403; body = @{ error = @{ message = 'Forbidden' } } })

        { Enable-CIPPMDEConnector -TenantFilter 'contoso.onmicrosoft.com' } | Should -Throw '*Failed to retrieve MDE connector state*'

        Should -Invoke New-GraphPOSTRequest -Times 0 -Exactly
    }

    It 'says why when Intune does not report the new connection yet' {
        $script:Answers.Enqueue($script:NotFound)
        $script:Answers.Enqueue($script:NotFound)

        { $script:Status = Enable-CIPPMDEConnector -TenantFilter 'contoso.onmicrosoft.com' } | Should -Not -Throw

        $script:Status.Success | Should -BeFalse
        $script:Status.ErrorMessage | Should -BeLike '*does not report it as up yet*'
    }
}
