BeforeAll {
    . (Join-Path $PSScriptRoot '../../Modules/CIPPCore/Public/ConvertTo-CIPPODataFilterValue.ps1')
    $RepoRoot = Split-Path -Parent (Split-Path -Parent (Split-Path -Parent $PSCommandPath))
    . (Join-Path $RepoRoot 'Modules/CIPPCore/Public/New-CippCustomScriptExecution.ps1')
    . (Join-Path $RepoRoot 'Modules/CIPPCore/Public/Get-CippErrorStatusCode.ps1')

    function Get-CippTable { param($tablename) @{ Context = 'ctx' } }
    function Get-CIPPAzDataTableEntity { param($Context, $Filter, $Property) }
    function Get-CIPPTextReplacement { param($TenantFilter, $Text) $Text }
    function Test-CustomScriptSecurity { param($ScriptContent) }
    function Get-CippSandboxData { param($ScriptContent, $TenantFilter) }
    function Invoke-CippSandboxScript { param($ScriptContent, $SandboxData, $ScriptParameters) }
    function Write-LogMessage { param($API, $tenant, $message, $sev) }

    function Get-CaughtStatus([scriptblock]$Thrower) {
        try { & $Thrower } catch { [int](Get-CippErrorStatusCode -ErrorRecord $_) }
    }
}

Describe 'New-CippCustomScriptExecution error contract' {
    BeforeEach {
        Mock Get-CIPPAzDataTableEntity { [pscustomobject]@{ RowKey = 'g-v1'; ScriptGuid = 'g'; Version = 1; ScriptContent = 'Get-Thing' } }
    }

    It 'throws ItemNotFoundException (404) when the script does not exist' {
        Mock Get-CIPPAzDataTableEntity { $null }
        { New-CippCustomScriptExecution -ScriptGuid 'missing' -TenantFilter 't' } |
            Should -Throw -ExceptionType ([System.Management.Automation.ItemNotFoundException]) -ExpectedMessage "Script with GUID 'missing' not found"
        Get-CaughtStatus { New-CippCustomScriptExecution -ScriptGuid 'missing' -TenantFilter 't' } | Should -Be 404
    }

    It 'throws ArgumentException (400) with the same message when the script fails the security check' {
        Mock Test-CustomScriptSecurity { throw "Security violation at line 1: Command 'Remove-Item' is not in the allowed list." }
        { New-CippCustomScriptExecution -ScriptGuid 'g' -TenantFilter 't' } |
            Should -Throw -ExceptionType ([System.ArgumentException]) -ExpectedMessage "Security violation at line 1: Command 'Remove-Item' is not in the allowed list."
    }

    It 'keeps an execution failure as a plain error (500)' {
        Mock Invoke-CippSandboxScript { [pscustomobject]@{ Output = $null; Errors = @('boom'); Terminating = $true; HadErrors = $true } }
        Get-CaughtStatus { New-CippCustomScriptExecution -ScriptGuid 'g' -TenantFilter 't' } | Should -Be 500
    }

    It 'returns the script output on success' {
        Mock Invoke-CippSandboxScript { [pscustomobject]@{ Output = @('row'); Errors = @(); Terminating = $false; HadErrors = $false } }
        New-CippCustomScriptExecution -ScriptGuid 'g' -TenantFilter 't' | Should -Be 'row'
    }
}

Describe 'New-CippCustomScriptExecution script read' {
    BeforeEach {
        $script:Contents = [System.Collections.Generic.List[string]]::new()
        Mock Invoke-CippSandboxScript { $script:Contents.Add($ScriptContent); [pscustomobject]@{ Output = @('row'); Errors = @(); Terminating = $false; HadErrors = $false } }
        Mock Get-CIPPAzDataTableEntity -ParameterFilter { $Property } {
            [pscustomobject]@{ RowKey = 'g-v1'; Version = 1 }
            [pscustomobject]@{ RowKey = 'g-v3'; Version = [double]3 }
            [pscustomobject]@{ RowKey = 'g-v2'; Version = 2 }
        }
        Mock Get-CIPPAzDataTableEntity -ParameterFilter { -not $Property } { [pscustomobject]@{ RowKey = 'g-v3'; Version = 3; ScriptContent = 'Get-V3' } }
    }

    It 'finds the latest version without its content, then reads the content of that version only' {
        $null = New-CippCustomScriptExecution -ScriptGuid 'g' -TenantFilter 't'

        # Row-split markers reassemble a split version; SplitOverProps would demand the content chunks.
        Should -Invoke Get-CIPPAzDataTableEntity -Times 1 -Exactly -ParameterFilter {
            $Filter -eq "PartitionKey eq 'CustomScript' and ScriptGuid eq 'g'" -and
            (($Property -join ',') -eq 'PartitionKey,RowKey,Version,OriginalEntityId,PartIndex,PartCount')
        }
        Should -Invoke Get-CIPPAzDataTableEntity -Times 1 -Exactly -ParameterFilter { -not $Property -and $Filter -eq "PartitionKey eq 'CustomScript' and RowKey eq 'g-v3'" }
        @($script:Contents) | Should -Be @('Get-V3')
    }

    It 'throws ItemNotFoundException (404) when the latest version disappears before its content is read' {
        Mock Get-CIPPAzDataTableEntity -ParameterFilter { -not $Property } { $null }
        $Script = [pscustomobject]@{ ScriptContent = 'caller scope must not leak in' }
        Get-CaughtStatus { New-CippCustomScriptExecution -ScriptGuid 'g' -TenantFilter 't' } | Should -Be 404
    }
}
