# The custom-script test run reads script metadata only: ScriptContent (50-200 KB per version) is read once, for the
# version New-CippCustomScriptExecution runs. A projected read returns a missing column as $null, so a latest version
# stored without Enabled must still count as enabled.

BeforeAll {
    $RepoRoot = Split-Path -Parent (Split-Path -Parent $PSScriptRoot)
    . (Join-Path $RepoRoot 'Modules/CIPPCore/Public/Invoke-CIPPTestCollection.ps1')
    . (Join-Path $RepoRoot 'Modules/CIPPTests/Public/Tests/Custom/Invoke-CippTestCustomScripts.ps1')

    function Get-CippTable { param($tablename) @{ Context = $tablename } }
    function Get-CIPPAzDataTableEntity { param($Context, $Filter, $Property) }
    function Add-CIPPAzDataTableEntity { param($Context, $Entity, [switch]$Force) }
    function Get-CippTestSuitePatterns { @{} }
    function New-CippCustomScriptExecution { param($ScriptGuid, $TenantFilter, $Parameters) }
    function Add-CippTestResult { param($TenantFilter, $TestId, $TestType, $Status, $ResultDataJson, $ResultMarkdown, $Risk, $Name, $Pillar, $UserImpact, $ImplementationEffort, $Category) }
    function Send-CIPPCustomTestAlert { param($TenantFilter, $Alerts) }
    function Get-CippException { param($Exception) @{ NormalizedError = "$($Exception.Exception.Message)" } }
    function Write-LogMessage { param($API, $tenant, $message, $sev, $LogData) }

    # What a projected read returns: every listed column, $null where the row has none.
    function New-ProjectedRow($Guid, $Version, $Enabled) {
        [pscustomobject]@{ PartitionKey = 'CustomScript'; RowKey = "$Guid-v$Version"; ScriptGuid = $Guid; Version = $Version; ScriptName = "Script $Guid"; Enabled = $Enabled; AlertOnFailure = $null; ResultMode = $null; AlertStatuses = $null; Risk = $null; Pillar = $null; UserImpact = $null; ImplementationEffort = $null; OriginalEntityId = $null; PartIndex = $null; PartCount = $null }
    }
}

Describe 'Custom script test run reads' {
    BeforeEach {
        $script:Rows = @(
            New-ProjectedRow 'nocolumn' 1 $false
            New-ProjectedRow 'nocolumn' 2 $null
            New-ProjectedRow 'disabled' 1 $true
            New-ProjectedRow 'disabled' 2 $false
            New-ProjectedRow 'enabled' 1 $true
        )
        Mock Get-CIPPAzDataTableEntity { foreach ($Row in $script:Rows) { if ($Filter -notmatch "ScriptGuid eq '([^']+)'" -or $Row.ScriptGuid -eq $Matches[1]) { $Row } } }
        Mock New-CippCustomScriptExecution { @() }
        Mock Add-CippTestResult {}
    }

    It 'Invoke-CIPPTestCollection lists enabled scripts from their metadata columns only' {
        Mock Invoke-CippTestCustomScripts {}

        $Summary = Invoke-CIPPTestCollection -SuiteName 'Custom' -TenantFilter 't'

        Should -Invoke Get-CIPPAzDataTableEntity -Times 1 -Exactly -ParameterFilter {
            $Filter -eq "PartitionKey eq 'CustomScript'" -and
            (($Property -join ',') -eq 'PartitionKey,RowKey,ScriptGuid,Version,Enabled,OriginalEntityId,PartIndex,PartCount')
        }
        $Summary.Total | Should -Be 2
        Should -Invoke Invoke-CippTestCustomScripts -Times 1 -Exactly -ParameterFilter { $ScriptGuid -eq 'nocolumn' }
        Should -Invoke Invoke-CippTestCustomScripts -Times 1 -Exactly -ParameterFilter { $ScriptGuid -eq 'enabled' }
        Should -Invoke Invoke-CippTestCustomScripts -Times 0 -Exactly -ParameterFilter { $ScriptGuid -eq 'disabled' }
    }

    It 'Invoke-CippTestCustomScripts reads every metadata column it uses and no ScriptContent' {
        Invoke-CippTestCustomScripts -Tenant 't' -ScriptGuid 'enabled'

        Should -Invoke Get-CIPPAzDataTableEntity -Times 1 -Exactly -ParameterFilter {
            $Filter -eq "PartitionKey eq 'CustomScript' and ScriptGuid eq 'enabled'" -and
            (($Property -join ',') -eq 'PartitionKey,RowKey,ScriptGuid,Version,ScriptName,Enabled,AlertOnFailure,ResultMode,AlertStatuses,Risk,Pillar,UserImpact,ImplementationEffort,OriginalEntityId,PartIndex,PartCount')
        }
        Should -Invoke Add-CippTestResult -Times 1 -Exactly -ParameterFilter { $TestId -eq 'CustomScript-enabled' -and $Status -eq 'Passed' -and $Risk -eq 'Medium' }
    }

    It 'Invoke-CippTestCustomScripts runs a latest version with no Enabled column and skips a disabled one' {
        Invoke-CippTestCustomScripts -Tenant 't' -ScriptGuid 'nocolumn'
        Invoke-CippTestCustomScripts -Tenant 't' -ScriptGuid 'disabled'

        Should -Invoke New-CippCustomScriptExecution -Times 1 -Exactly
        Should -Invoke New-CippCustomScriptExecution -Times 1 -Exactly -ParameterFilter { $ScriptGuid -eq 'nocolumn' }
    }
}
