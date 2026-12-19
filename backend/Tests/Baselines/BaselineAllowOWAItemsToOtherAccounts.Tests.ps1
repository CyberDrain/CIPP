# AllowOWAItemsToOtherAccounts: a declarative definition over the OwaMailboxPolicy cache.
# The engine's own render feeds the generic ExoRequest executor.

BeforeAll {
    $script:RepoRoot = Split-Path -Parent (Split-Path -Parent (Split-Path -Parent $PSCommandPath))
    $Baselines = Join-Path $script:RepoRoot 'Modules/CIPPBaselines/Public'

    function New-ExoRequest { param($tenantid, $cmdlet, $cmdParams, $useSystemMailbox, [switch]$Compliance) }
    function Write-LogMessage { param($API, $tenant, $message, $Sev, $LogData) }
    function Get-CIPPTextReplacement { param($TenantFilter, $Text, [switch]$EscapeForJson) $Text }

    . (Join-Path $Baselines 'Helpers/Expand-CIPPBaselineToken.ps1')
    . (Join-Path $Baselines 'Executors/Invoke-CIPPBaselineExoRequest.ps1')

    # The engine's own $Render, lifted out of Invoke-CIPPBaselineStandard so the test runs it verbatim.
    $Ast = [System.Management.Automation.Language.Parser]::ParseFile((Join-Path $Baselines 'Helpers/Invoke-CIPPBaselineStandard.ps1'), [ref]$null, [ref]$null)
    $Assign = $Ast.Find({ param($n) $n -is [System.Management.Automation.Language.AssignmentStatementAst] -and $n.Left.Extent.Text -eq '$Render' }, $true)
    $script:Render = [scriptblock]::Create($Assign.Right.Expression.Extent.Text.Trim('{', '}'))
    function Invoke-Render { param($Definition, $Template, $Variables) $TenantFilter = 'contoso.onmicrosoft.com'; & $script:Render $Template $Variables }

    $script:Definition = Get-Content -Raw (Join-Path $script:RepoRoot 'Config/BaselineStandards/Exchange Standards/AllowOWAItemsToOtherAccounts.json') | ConvertFrom-Json
}

Describe 'AllowOWAItemsToOtherAccounts definition' {
    It 'defaults the switch to allowing moves between accounts' {
        $Variable = $script:Definition.variables.itemsToOtherAccountsEnabled
        $Variable.type | Should -Be 'switch'
        $Variable.default | Should -BeTrue
    }

    It 'grades a subset and writes through the generic Exchange executor' {
        $script:Definition.compare | Should -Be 'subset'
        $script:Definition.remediate.executor | Should -Be 'ExoRequest'
        $script:Definition.PSObject.Properties.Name | Should -Not -Contain 'prepare'
    }

    It 'reads only the default OWA mailbox policy from the cache' {
        $script:Definition.read.cacheType | Should -Be 'OwaMailboxPolicy'
        @($script:Definition.read.filter).Count | Should -Be 1
        $script:Definition.read.filter[0].property | Should -Be 'Identity'
        $script:Definition.read.filter[0].value | Should -Be 'OwaMailboxPolicy-Default'
    }

    It 'grades the cached ItemsToOtherAccountsEnabled against the switch as a boolean (<Value>)' -ForEach @(
        @{ Value = $true }
        @{ Value = $false }
    ) {
        $Expected = Invoke-Render -Definition $script:Definition -Template $script:Definition.expected -Variables ([pscustomobject]@{ itemsToOtherAccountsEnabled = $Value })
        @($Expected.PSObject.Properties.Name) | Should -Be @('ItemsToOtherAccountsEnabled')
        $Expected.ItemsToOtherAccountsEnabled | Should -BeOfType [bool]
        $Expected.ItemsToOtherAccountsEnabled | Should -Be $Value
    }

    It 'remediates with one Set-OwaMailboxPolicy on the default policy carrying only the switch (<Value>)' -ForEach @(
        @{ Value = $true }
        @{ Value = $false }
    ) {
        Mock New-ExoRequest {}
        $Spec = Invoke-Render -Definition $script:Definition -Template $script:Definition.remediate -Variables ([pscustomobject]@{ itemsToOtherAccountsEnabled = $Value })
        Invoke-CIPPBaselineExoRequest -Remediate $Spec -TenantFilter 'contoso.onmicrosoft.com' -Current ([pscustomobject]@{ ItemsToOtherAccountsEnabled = $null })
        Should -Invoke New-ExoRequest -Times 1 -Exactly
        Should -Invoke New-ExoRequest -Times 1 -Exactly -ParameterFilter {
            $tenantid -eq 'contoso.onmicrosoft.com' -and $cmdlet -eq 'Set-OwaMailboxPolicy' -and @($cmdParams.Keys).Count -eq 2 -and
            $cmdParams['Identity'] -ceq 'OwaMailboxPolicy-Default' -and $cmdParams['ItemsToOtherAccountsEnabled'] -is [bool] -and $cmdParams['ItemsToOtherAccountsEnabled'] -eq $Value
        }
    }
}
