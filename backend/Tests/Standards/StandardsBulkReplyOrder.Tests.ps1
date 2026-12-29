# Graph answers a $batch in any order, so each reply must be matched to its request by id. The
# standards below matched by position and logged a refused change under another account's name.

BeforeDiscovery {
    $script:Cases = @(
        @{ Function = 'Invoke-CIPPStandardDisableGuests'; Settings = @{ remediate = $true; days = 90 } }
        @{ Function = 'Invoke-CIPPStandardDisableInactiveUsers'; Settings = @{ remediate = $true; days = 90 } }
        @{ Function = 'Invoke-CIPPStandardDisableResourceMailbox'; Settings = @{ remediate = $true } }
        @{ Function = 'Invoke-CIPPStandardDisableSharedMailbox'; Settings = @{ remediate = $true } }
        @{ Function = 'Invoke-CIPPStandardTeamsDisableResourceAccounts'; Settings = @{ remediate = $true } }
        @{ Function = 'Invoke-CIPPStandardSecureScoreRemediation'; Settings = @{ remediate = $true; Ignored = @('item1', 'item2', 'item3', 'item4') } }
        @{ Function = 'Invoke-CIPPBaselineSecureScoreRemediation'; Settings = $null }
    )
}

BeforeAll {
    $RepoRoot = Split-Path -Parent (Split-Path -Parent (Split-Path -Parent $PSCommandPath))
    $script:ModulesPath = Join-Path $RepoRoot 'Modules'

    function Test-CIPPStandardLicense { [CmdletBinding()] param($StandardName, $TenantFilter, $Preset, [switch]$SkipLog, $RequiredCapabilities) }
    function New-CIPPDbRequest { [CmdletBinding()] param($TenantFilter, $Type, $Fields) }
    function New-ExoRequest { [CmdletBinding()] param($tenantid, $cmdlet, $cmdParams, $Select) }
    function New-TeamsRequestV2 { [CmdletBinding()] param($TenantFilter, $Path, $QueryParameters) }
    function New-GraphGetRequest { [CmdletBinding()] param($uri, $tenantid, $scope, $AsApp) }
    function New-GraphBulkRequest { [CmdletBinding()] param($tenantid, $Requests) }
    function Set-CIPPDBCacheUsers { [CmdletBinding()] param($TenantFilter) }
    function Set-CIPPStandardsCompareField { [CmdletBinding()] param($FieldName, $CurrentValue, $ExpectedValue, $TenantFilter) }
    function Write-LogMessage { [CmdletBinding()] param($API, $tenant, $message, $sev, $LogData) }
    function Get-NormalizedError { [CmdletBinding()] param($Message) $Message }
    function Get-CippException { [CmdletBinding()] param($Exception) @{ NormalizedError = $Exception.Exception.Message } }
    . (Get-ChildItem -Path $script:ModulesPath -Recurse -Filter 'Get-CIPPLastSignInDateTime.ps1' -File | Select-Object -First 1).FullName
}

Describe 'a refused change is logged under its own name when Graph replies out of order' {
    BeforeEach {
        $script:logs = [System.Collections.Generic.List[object]]::new()
        $script:Names = 'item1', 'item2', 'item3', 'item4'
        $Old = (Get-Date).AddDays(-400).ToUniversalTime().ToString('o')

        Mock Test-CIPPStandardLicense { $true }
        Mock Set-CIPPDBCacheUsers { }
        Mock Write-LogMessage { $script:logs.Add(@{ Message = $message; Sev = $sev }) }
        Mock New-CIPPDbRequest {
            foreach ($Name in $script:Names) { [pscustomobject]@{ id = $Name; userPrincipalName = $Name; accountEnabled = $true; onPremisesSyncEnabled = $null; assignedLicenses = @(); userType = 'Member' } }
        }
        Mock New-ExoRequest {
            foreach ($Name in $script:Names) { [pscustomobject]@{ ExternalDirectoryObjectId = $Name; UserPrincipalName = $Name; DisplayName = $Name; RecipientTypeDetails = 'SharedMailbox' } }
        }
        Mock New-TeamsRequestV2 {
            [pscustomobject]@{
                skipToken            = $null
                applicationInstances = @(foreach ($Name in $script:Names) { [pscustomobject]@{ objectId = $Name; userPrincipalName = $Name; displayName = $Name } })
            }
        }
        Mock New-GraphGetRequest {
            if ($uri -notlike '*/users*') { return @() }
            foreach ($Name in $script:Names) {
                [pscustomobject]@{
                    id = $Name; userPrincipalName = $Name; accountEnabled = $true; createdDateTime = $Old
                    signInActivity = [pscustomobject]@{ lastSignInDateTime = $Old; lastNonInteractiveSignInDateTime = $Old; lastSuccessfulSignInDateTime = $Old }
                }
            }
        }
        # Replies come back last to first, and item2 is the one Graph refuses.
        Mock New-GraphBulkRequest {
            $Replies = foreach ($Request in $Requests) {
                if ($Request.url -like '*/item2') {
                    [pscustomobject]@{ id = "$($Request.id)"; status = 403; body = [pscustomobject]@{ error = [pscustomobject]@{ message = 'Insufficient privileges' } } }
                } else {
                    [pscustomobject]@{ id = "$($Request.id)"; status = 204; body = $null }
                }
            }
            [array]::Reverse($Replies)
            $Replies
        }
    }

    It '<Function>' -ForEach $script:Cases {
        . (Get-ChildItem -Path $script:ModulesPath -Recurse -Filter "$Function.ps1" -File | Select-Object -First 1).FullName

        if ($Settings) {
            & $Function -Tenant 'contoso.onmicrosoft.com' -Settings $Settings
        } else {
            $Controls = foreach ($Name in $script:Names) { [pscustomobject]@{ Control = $Name; State = 'ignored'; Reason = 'Ignored' } }
            & $Function -TenantFilter 'contoso.onmicrosoft.com' -Current ([pscustomobject]@{ driftedControls = @($Controls) })
        }

        $Failed = @($script:logs | Where-Object { $_.Sev -eq 'Error' })
        $Failed.Count | Should -Be 1
        $Failed[0].Message | Should -Match 'item2'
        @($script:logs | Where-Object { $_.Sev -eq 'Info' -and $_.Message -match 'item2' }) | Should -BeNullOrEmpty
    }

    It 'Invoke-CIPPStandardDisableInactiveUsers reports only the refused account as still enabled' {
        . (Get-ChildItem -Path $script:ModulesPath -Recurse -Filter 'Invoke-CIPPStandardDisableInactiveUsers.ps1' -File | Select-Object -First 1).FullName
        Mock Set-CIPPStandardsCompareField { $script:Reported = $CurrentValue }

        Invoke-CIPPStandardDisableInactiveUsers -Tenant 'contoso.onmicrosoft.com' -Settings @{ remediate = $true; report = $true; days = 90 }

        @($script:Reported.UsersDisabledAccountDetails.userPrincipalName) | Should -Be @('item2')
    }
}

Describe 'batch replies are never matched by position' {
    It 'no backend function reads a New-GraphBulkRequest reply by loop counter' {
        $Files = Get-ChildItem -Path $script:ModulesPath -Recurse -Filter '*.ps1' -File | Select-String -Pattern 'New-GraphBulkRequest' -List
        $Files.Count | Should -BeGreaterThan 50

        $Positional = foreach ($File in $Files) {
            $Ast = [System.Management.Automation.Language.Parser]::ParseFile($File.Path, [ref]$null, [ref]$null)
            $Assignments = $Ast.FindAll({ param($n) $n -is [System.Management.Automation.Language.AssignmentStatementAst] }, $true)
            $Replies = @($Assignments | Where-Object { $_.Right.Extent.Text -match '^\W*New-GraphBulkRequest\b' } | ForEach-Object { [regex]::Escape($_.Left.Extent.Text) })
            if (-not $Replies) { continue }
            foreach ($Loop in $Ast.FindAll({ param($n) $n -is [System.Management.Automation.Language.ForStatementAst] }, $true)) {
                # $BulkResults[$i] and @($BulkResults)[$i]
                if ($Loop.Body.Extent.Text -match "(?:$($Replies -join '|'))\)?\[\`$\w+\]") { "$($File.Filename):$($Loop.Extent.StartLineNumber)" }
            }
        }

        $Positional | Should -BeNullOrEmpty
    }
}
