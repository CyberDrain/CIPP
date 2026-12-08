BeforeAll {
    $RepoRoot = Split-Path -Parent (Split-Path -Parent (Split-Path -Parent $PSCommandPath))
    $StandardPath = Join-Path $RepoRoot 'Modules/CIPPStandards/Public/Standards/Invoke-CIPPStandardEnableLitigationHold.ps1'

    function Test-CIPPStandardLicense { [CmdletBinding()] param($StandardName, $TenantFilter, $Preset) $true }
    function New-ExoRequest { [CmdletBinding()] param($tenantid, $cmdlet, $cmdParams, $Select, [switch]$StreamPages) }
    function New-ExoBulkRequest { [CmdletBinding()] param($tenantid, $cmdletArray) }
    function Write-LogMessage { [CmdletBinding()] param($API, $tenant, $message, $sev, $LogData) }
    function Write-StandardsAlert { [CmdletBinding()] param($message, $object, $tenant, $standardName, $standardId) }
    function Set-CIPPStandardsCompareField { [CmdletBinding()] param($FieldName, $CurrentValue, $ExpectedValue, $Tenant) }
    function Get-NormalizedError { [CmdletBinding()] param($Message) $Message }

    . $StandardPath

    $script:Mailboxes = @(
        [pscustomobject]@{ UserPrincipalName = 'none@contoso.com'; PersistedCapabilities = @('EXCHANGE_S_ENTERPRISE'); LitigationHoldEnabled = $false; LitigationHoldDuration = 'Unlimited' }
        [pscustomobject]@{ UserPrincipalName = 'short@contoso.com'; PersistedCapabilities = @('EXCHANGE_S_ENTERPRISE'); LitigationHoldEnabled = $true; LitigationHoldDuration = '30.00:00:00' }
        [pscustomobject]@{ UserPrincipalName = 'equal@contoso.com'; PersistedCapabilities = @('EXCHANGE_S_ENTERPRISE'); LitigationHoldEnabled = $true; LitigationHoldDuration = '3650.00:00:00' }
        [pscustomobject]@{ UserPrincipalName = 'long@contoso.com'; PersistedCapabilities = @('EXCHANGE_S_ENTERPRISE'); LitigationHoldEnabled = $true; LitigationHoldDuration = '7300.00:00:00' }
        [pscustomobject]@{ UserPrincipalName = 'forever@contoso.com'; PersistedCapabilities = @('EXCHANGE_S_ENTERPRISE'); LitigationHoldEnabled = $true; LitigationHoldDuration = 'Unlimited' }
        [pscustomobject]@{ UserPrincipalName = 'unknown-status@contoso.com'; PersistedCapabilities = @('EXCHANGE_S_ENTERPRISE'); LitigationHoldDuration = '7300.00:00:00' }
        [pscustomobject]@{ UserPrincipalName = 'unknown-duration@contoso.com'; PersistedCapabilities = @('EXCHANGE_S_ENTERPRISE'); LitigationHoldEnabled = $true; LitigationHoldDuration = $null }
        [pscustomobject]@{ UserPrincipalName = 'unlicensed@contoso.com'; PersistedCapabilities = @('EXCHANGE_S_STANDARD'); LitigationHoldEnabled = $true; LitigationHoldDuration = '30.00:00:00' }
    )
}

Describe 'Invoke-CIPPStandardEnableLitigationHold' {
    BeforeEach {
        $script:Sent = $null
        Mock New-ExoRequest {
            if ($cmdParams.Filter) {
                [pscustomobject]@{ Value = $script:Mailboxes.Where({ $_.LitigationHoldEnabled -eq $false }) }
            } else {
                [pscustomobject]@{ Value = $script:Mailboxes[0..3] }
                [pscustomobject]@{ Value = $script:Mailboxes[4..7] }
            }
        }
        Mock New-ExoBulkRequest { $script:Sent = @($cmdletArray) }
        Mock Write-StandardsAlert { }
        Mock Set-CIPPStandardsCompareField { }
        Mock Write-LogMessage { }
    }

    It 'with days "<Days>" reads <Read> and sets a hold on <Expected>' -ForEach @(
        @{ Days = ''; Read = 'only mailboxes without a hold'; Expected = @('none@contoso.com'); Duration = $null }
        @{ Days = 'abc'; Read = 'only mailboxes without a hold'; Expected = @('none@contoso.com'); Duration = $null }
        @{ Days = '0'; Read = 'only mailboxes without a hold'; Expected = @('none@contoso.com'); Duration = $null }
        @{ Days = '3650'; Read = 'every mailbox'; Expected = @('none@contoso.com', 'short@contoso.com'); Duration = '3650' }
        @{ Days = ' +3650 '; Read = 'every mailbox'; Expected = @('none@contoso.com', 'short@contoso.com'); Duration = '3650' }
        @{ Days = 'Unlimited'; Read = 'every mailbox'; Expected = @('none@contoso.com', 'short@contoso.com', 'equal@contoso.com', 'long@contoso.com'); Duration = 'Unlimited' }
    ) {
        Invoke-CIPPStandardEnableLitigationHold -Tenant 'contoso.onmicrosoft.com' -Settings ([pscustomobject]@{ remediate = $true; days = $Days })

        $Filtered = $Read -eq 'only mailboxes without a hold'
        Should -Invoke New-ExoRequest -Times 1 -Exactly -ParameterFilter {
            [bool]$cmdParams.Filter -eq $Filtered -and ($cmdParams.ResultSize -eq 'Unlimited') -ne $Filtered -and $StreamPages.IsPresent -and ($Select -like '*LitigationHoldDuration*') -ne $Filtered
        }
        @($script:Sent.CmdletInput.Parameters.Identity) | Should -Be $Expected
        foreach ($Parameters in $script:Sent.CmdletInput.Parameters) {
            $Parameters.LitigationHoldEnabled | Should -BeTrue
            $Parameters['LitigationHoldDuration'] | Should -Be $Duration
        }
    }

    It 'sends nothing with days "<Days>" when no mailbox needs a hold' -ForEach @(@{ Days = '' }, @{ Days = '3650' }) {
        Mock New-ExoRequest {
            [pscustomobject]@{ Value = @(if (-not $cmdParams.Filter) { $script:Mailboxes[2..3] }) }
        }

        Invoke-CIPPStandardEnableLitigationHold -Tenant 'contoso.onmicrosoft.com' -Settings ([pscustomobject]@{ remediate = $true; days = $Days })

        Should -Invoke New-ExoBulkRequest -Times 0 -Exactly
        Should -Invoke Write-LogMessage -Times 1 -Exactly -ParameterFilter { $message -eq 'Litigation Hold already enabled for all accounts' }
    }

    It 'does not write when a mailbox page fails after returning an offender' {
        Mock New-ExoRequest {
            [pscustomobject]@{ Value = $script:Mailboxes[0..1] }
            throw 'Could not read the next page'
        }

        Invoke-CIPPStandardEnableLitigationHold -Tenant 'contoso.onmicrosoft.com' -Settings ([pscustomobject]@{ remediate = $true; days = '3650' })

        Should -Invoke New-ExoBulkRequest -Times 0 -Exactly
        Should -Invoke Write-LogMessage -Times 1 -Exactly -ParameterFilter { $sev -eq 'Error' -and $message -like '*Could not read the next page*' }
    }

    It 'checks a short hold beyond the first 1000 mailboxes' {
        Mock New-ExoRequest {
            [pscustomobject]@{ Value = @($script:Mailboxes[2]) * 1000 }
            if ($cmdParams.ResultSize -eq 'Unlimited') {
                [pscustomobject]@{ Value = @($script:Mailboxes[1]) }
            }
        }

        Invoke-CIPPStandardEnableLitigationHold -Tenant 'contoso.onmicrosoft.com' -Settings ([pscustomobject]@{ remediate = $true; days = '3650' })

        @($script:Sent.CmdletInput.Parameters.Identity) | Should -Be @('short@contoso.com')
    }

    It 'reports and alerts on missing, short and unreadable holds' {
        Invoke-CIPPStandardEnableLitigationHold -Tenant 'contoso.onmicrosoft.com' -Settings ([pscustomobject]@{ report = $true; alert = $true; days = '3650' })

        Should -Invoke Write-StandardsAlert -Times 1 -Exactly -ParameterFilter {
            $message -eq 'Mailboxes with missing, short or unreadable Litigation Hold: 4' -and @($object.UserPrincipalName) -join ',' -eq 'none@contoso.com,short@contoso.com,unknown-status@contoso.com,unknown-duration@contoso.com'
        }
        Should -Invoke Set-CIPPStandardsCompareField -Times 1 -Exactly -ParameterFilter { @($CurrentValue.EnableLitigationHold.UserPrincipalName) -join ',' -eq 'none@contoso.com,short@contoso.com,unknown-status@contoso.com,unknown-duration@contoso.com' }
        Should -Invoke New-ExoBulkRequest -Times 0 -Exactly
    }

    It 'reports mailboxes whose hold status or duration cannot be read and never writes them' {
        Invoke-CIPPStandardEnableLitigationHold -Tenant 'contoso.onmicrosoft.com' -Settings ([pscustomobject]@{ remediate = $true; report = $true; days = '3650' })

        Should -Invoke Set-CIPPStandardsCompareField -Times 1 -Exactly -ParameterFilter {
            $CurrentValue.EnableLitigationHold.UserPrincipalName -contains 'unknown-status@contoso.com' -and
            $CurrentValue.EnableLitigationHold.UserPrincipalName -contains 'unknown-duration@contoso.com'
        }
        @($script:Sent.CmdletInput.Parameters.Identity) | Should -Not -Contain 'unknown-status@contoso.com'
        @($script:Sent.CmdletInput.Parameters.Identity) | Should -Not -Contain 'unknown-duration@contoso.com'
        Should -Invoke Write-LogMessage -Times 1 -Exactly -ParameterFilter {
            $sev -eq 'Warning' -and $message -like '*status or duration could not be read for 2 mailboxes*' -and
            $message -like '*unknown-status@contoso.com*' -and $message -like '*unknown-duration@contoso.com*'
        }
    }

    It 'sends nothing when the only mailbox to fix has a duration that cannot be read' {
        Mock New-ExoRequest { [pscustomobject]@{ Value = @($script:Mailboxes[6]) } }

        Invoke-CIPPStandardEnableLitigationHold -Tenant 'contoso.onmicrosoft.com' -Settings ([pscustomobject]@{ remediate = $true; days = '3650' })

        Should -Invoke New-ExoBulkRequest -Times 0 -Exactly
    }

    It 'logs each mailbox it is about to change with its hold before the change' {
        Invoke-CIPPStandardEnableLitigationHold -Tenant 'contoso.onmicrosoft.com' -Settings ([pscustomobject]@{ remediate = $true; days = '3650' })

        Should -Invoke Write-LogMessage -Times 1 -Exactly -ParameterFilter {
            $sev -eq 'Info' -and $message -eq 'EnableLitigationHold: changing 2 mailboxes, hold before the change: none@contoso.com (no hold), short@contoso.com (30.00:00:00)' -and
            (@($LogData) -join '|') -eq 'none@contoso.com (no hold)|short@contoso.com (30.00:00:00)'
        }
    }

    It 'names the first 100 mailboxes in the change line and keeps all of them in its log data' {
        Mock New-ExoRequest {
            [pscustomobject]@{ Value = @(foreach ($i in 1..101) { [pscustomobject]@{ UserPrincipalName = "u$i@contoso.com"; PersistedCapabilities = @('EXCHANGE_S_ENTERPRISE'); LitigationHoldEnabled = $true; LitigationHoldDuration = '30.00:00:00' } }) }
        }

        Invoke-CIPPStandardEnableLitigationHold -Tenant 'contoso.onmicrosoft.com' -Settings ([pscustomobject]@{ remediate = $true; days = '3650' })

        @($script:Sent).Count | Should -Be 101
        Should -Invoke Write-LogMessage -Times 1 -Exactly -ParameterFilter {
            $message -like 'EnableLitigationHold: changing 101 mailboxes*u100@contoso.com (30.00:00:00) and 1 more (all in this entry''s log data)' -and
            $message -notlike '*u101@*' -and @($LogData).Count -eq 101
        }
    }

    It 'keeps the alert text when no days are set' {
        Invoke-CIPPStandardEnableLitigationHold -Tenant 'contoso.onmicrosoft.com' -Settings ([pscustomobject]@{ alert = $true; days = '' })

        Should -Invoke Write-StandardsAlert -Times 1 -Exactly -ParameterFilter { $message -eq 'Mailboxes without Litigation Hold: 1' }
    }
}
