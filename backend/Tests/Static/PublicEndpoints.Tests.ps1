# A .ROLE Public endpoint skips every role and tenant check, and Easy Auth lets /api/Public* through without a sign-in
# (Set-CIPPSSOEasyAuth excludes the whole prefix). Adding or renaming one must be a reviewed decision, not a side effect.

BeforeAll {
    $BackendRoot = Split-Path -Parent (Split-Path -Parent (Split-Path -Parent $PSCommandPath))
    $RepoRoot = Split-Path -Parent $BackendRoot

    # Reachable without signing in: each authenticates its caller itself, or has nothing to protect.
    $script:Anonymous = @('Invoke-PublicMcpRegister', 'Invoke-PublicPhishingCheck', 'Invoke-PublicPing', 'Invoke-PublicWebhooks')
    # Needs a sign-in, but no CIPP role: a user without one uses it to ask for their access to be checked again.
    $script:SignedInOnly = @('Invoke-ExecRefreshMyAccess')

    $script:Functions = foreach ($File in Get-ChildItem -Path (Join-Path $BackendRoot 'Modules/CIPPHTTP/Public/Entrypoints') -Filter 'Invoke-*.ps1' -File -Recurse) {
        $Ast = [System.Management.Automation.Language.Parser]::ParseFile($File.FullName, [ref]$null, [ref]$null)
        foreach ($Function in $Ast.FindAll({ $args[0] -is [System.Management.Automation.Language.FunctionDefinitionAst] }, $false)) {
            $Help = $Function.GetHelpContent()
            [pscustomobject]@{ Name = $Function.Name; Public = $Help -and @("$($Help.Role)" -split ',').Trim() -contains 'Public' }
        }
    }
    $script:ExcludedPaths = foreach ($Settings in Get-ChildItem -Path (Join-Path $RepoRoot 'build/config') -Filter 'appsettings.*.json') {
        foreach ($Path in (Get-Content -Path $Settings.FullName -Raw | ConvertFrom-Json).App.Setup.ExcludedPaths) {
            [pscustomobject]@{ File = $Settings.Name; Path = $Path }
        }
    }
}

Describe 'Public endpoints' {
    It 'are only the approved ones' {
        $script:Functions.Count | Should -BeGreaterThan 400
        @($script:Functions.Where({ $_.Public }).Name | Sort-Object) | Should -Be @(($script:Anonymous + $script:SignedInOnly) | Sort-Object)
    }

    It 'named Public* are all approved to be reached without a sign-in' {
        @($script:Functions.Where({ $_.Name -like 'Invoke-Public*' }).Name | Sort-Object) | Should -Be @($script:Anonymous | Sort-Object)
    }

    It 'are the only API paths Easy Auth lets through without a sign-in' {
        $script:ExcludedPaths.Count | Should -BeGreaterThan 0
        $Offenders = foreach ($Entry in $script:ExcludedPaths) {
            if ($Entry.Path -notmatch '^/api/(?<Name>[^/*]+)$') { continue }
            if ($script:Anonymous -notcontains "Invoke-$($Matches.Name)") { "$($Entry.File): $($Entry.Path)" }
        }
        $Offenders | Should -BeNullOrEmpty
    }
}
