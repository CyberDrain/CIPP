BeforeAll {
    $RepoRoot = Split-Path -Parent (Split-Path -Parent (Split-Path -Parent $PSCommandPath))
    function New-ExoRequest { param($tenantid, $cmdlet, $cmdParams, [switch]$Compliance, [switch]$AsApp, $useSystemMailbox) }
    function Write-LogMessage { param($headers, $API, $tenant, $message, $sev, $LogData) }
    function Get-CippTable { param($tablename) @{} }
    function Get-CIPPAzDataTableEntity { param($Filter) }
    function Set-CIPPStandardsCompareField { param($FieldName, $CurrentValue, $ExpectedValue, $TenantFilter) }
    function Write-StandardsAlert { param($message, $object, $tenant, $standardName, $standardId) }

    . (Join-Path $RepoRoot 'Modules/CIPPStandards/Public/Standards/Invoke-CIPPStandardRetentionCompliancePolicyTemplate.ps1')
}

Describe 'Invoke-CIPPStandardRetentionCompliancePolicyTemplate report' {
    BeforeEach {
        Mock New-ExoRequest {
            switch ($cmdlet) {
                'Get-RetentionCompliancePolicy' {
                    if ($cmdParams.TeamsPolicyOnly) { [pscustomobject]@{ Name = 'Legacy Teams' } } else { [pscustomobject]@{ Name = 'Mail 7 years' } }
                }
                'Get-AppRetentionCompliancePolicy' { [pscustomobject]@{ Name = 'Teams chats 7 years' } }
            }
        }
        Mock Get-CIPPAzDataTableEntity {
            [pscustomobject]@{ JSON = '{"name":"Mail 7 years"}' }
            [pscustomobject]@{ JSON = '{"name":"Legacy Teams"}' }
            [pscustomobject]@{ JSON = '{"name":"Teams chats 7 years"}' }
            [pscustomobject]@{ JSON = '{"name":"Not deployed"}' }
        }
        Mock Set-CIPPStandardsCompareField {}
        Mock Write-StandardsAlert {}
    }

    It 'counts Teams-only and app retention policies as deployed' {
        Invoke-CIPPStandardRetentionCompliancePolicyTemplate -Tenant 'contoso.onmicrosoft.com' -Settings ([pscustomobject]@{ report = $true; retentionCompliancePolicyTemplate = @('t1', 't2', 't3', 't4') })

        Should -Invoke Set-CIPPStandardsCompareField -Times 1 -Exactly -ParameterFilter {
            (@($CurrentValue.MissingPolicies) -join '|') -eq 'Not deployed'
        }
        Should -Invoke New-ExoRequest -Times 1 -Exactly -ParameterFilter { $cmdlet -eq 'Get-AppRetentionCompliancePolicy' -and $tenantid -eq 'contoso.onmicrosoft.com' -and $AsApp }
    }

    It 'does not publish a partial comparison when the <Read> read fails' -ForEach @(
        @{ Read = 'Teams-only'; Filter = { $cmdlet -eq 'Get-RetentionCompliancePolicy' -and $cmdParams.TeamsPolicyOnly } }
        @{ Read = 'app retention'; Filter = { $cmdlet -eq 'Get-AppRetentionCompliancePolicy' } }
    ) {
        Mock New-ExoRequest { throw 'Retention policy read failed' } -ParameterFilter $Filter

        {
            Invoke-CIPPStandardRetentionCompliancePolicyTemplate -Tenant 'contoso.onmicrosoft.com' -Settings ([pscustomobject]@{
                    report = $true
                    alert = $true
                    retentionCompliancePolicyTemplate = @('t1', 't2', 't3', 't4')
                })
        } | Should -Throw '*Retention policy read failed*'

        Should -Invoke Set-CIPPStandardsCompareField -Times 0
        Should -Invoke Write-StandardsAlert -Times 0
    }
}
