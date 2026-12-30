# The alert form saves a single-input alert's number as a plain value (InputValue: "60"), not as an object.

BeforeAll {
    $RepoRoot = Split-Path -Parent (Split-Path -Parent (Split-Path -Parent $PSCommandPath))

    function New-GraphGetRequest { param($uri, $tenantid) }
    function Write-AlertTrace { param($cmdletName, $tenantFilter, $data) }

    foreach ($Name in 'ApnCertExpiry', 'DepTokenExpiry', 'VppTokenExpiry', 'SmtpAuthSuccess') {
        . (Join-Path $RepoRoot "Modules/CIPPAlerts/Public/Alerts/Get-CIPPAlert$Name.ps1")
    }
}

Describe 'Get-CIPPAlert<Name> warning window' -ForEach @(
    @{ Name = 'ApnCertExpiry' }
    @{ Name = 'DepTokenExpiry' }
    @{ Name = 'VppTokenExpiry' }
) {
    BeforeEach {
        $script:Reported = $null
        Mock Write-AlertTrace { $script:Reported = @($data | Where-Object { $_ }).Count }
        Mock New-GraphGetRequest {
            $Expires = [datetime]::UtcNow.AddDays($script:ExpiresIn)
            [pscustomobject]@{ expirationDateTime = $Expires; tokenExpirationDateTime = $Expires; state = 'valid' }
        }
    }

    It 'expiring in <ExpiresIn> days with input <InputValue> reports <Expected>' -ForEach @(
        @{ ExpiresIn = 45; InputValue = '60'; Expected = 1 }
        @{ ExpiresIn = 45; InputValue = 60; Expected = 1 }
        @{ ExpiresIn = 20; InputValue = '10'; Expected = 0 }
        @{ ExpiresIn = 45; InputValue = @{ DaysUntilExpiry = '60' }; Expected = 1 }
        @{ ExpiresIn = 20; InputValue = $null; Expected = 1 }
        @{ ExpiresIn = 45; InputValue = $null; Expected = 0 }
        @{ ExpiresIn = 20; InputValue = ''; Expected = 1 }
        @{ ExpiresIn = 20; InputValue = 'abc'; Expected = 1 }
        @{ ExpiresIn = 20; InputValue = -1; Expected = 1 }
        @{ ExpiresIn = 20; InputValue = @{ DaysUntilExpiry = '' }; Expected = 1 }
    ) {
        $script:ExpiresIn = $ExpiresIn
        & "Get-CIPPAlert$Name" -InputValue $InputValue -TenantFilter 'contoso.onmicrosoft.com'
        $script:Reported | Should -Be $Expected
    }

    It 'does not resolve open alerts when Graph fails' {
        Mock New-GraphGetRequest { throw 'Forbidden' }
        & "Get-CIPPAlert$Name" -InputValue '60' -TenantFilter 'contoso.onmicrosoft.com'
        Should -Invoke Write-AlertTrace -Times 0 -Exactly
    }
}

Describe 'Get-CIPPAlertSmtpAuthSuccess look-back window' {
    It 'input <InputValue> looks back <Expected> days' -ForEach @(
        @{ InputValue = '14'; Expected = 14 }
        @{ InputValue = 30; Expected = 30 }
        @{ InputValue = '90'; Expected = 30 }
        @{ InputValue = @{ SmtpAuthSuccessDays = '14' }; Expected = 14 }
        @{ InputValue = $null; Expected = 7 }
        @{ InputValue = ''; Expected = 7 }
        @{ InputValue = 'abc'; Expected = 7 }
    ) {
        Mock Write-AlertTrace { }
        Mock New-GraphGetRequest { $script:Uri = $uri }
        $script:Uri = $null
        Get-CIPPAlertSmtpAuthSuccess -InputValue $InputValue -TenantFilter 'contoso.onmicrosoft.com'
        $script:Uri -match 'createdDateTime ge (\S+) and createdDateTime le (\S+)' | Should -BeTrue
        ([datetimeoffset]$Matches[2] - [datetimeoffset]$Matches[1]).TotalDays | Should -Be $Expected
        Should -Invoke Write-AlertTrace -Times 1 -Exactly -ParameterFilter { -not $data }
    }

    It 'does not resolve open alerts when Graph fails' {
        Mock Write-AlertTrace { }
        Mock New-GraphGetRequest { throw 'Forbidden' }
        Get-CIPPAlertSmtpAuthSuccess -InputValue '14' -TenantFilter 'contoso.onmicrosoft.com'
        Should -Invoke Write-AlertTrace -Times 0 -Exactly
    }
}

Describe 'Every alert with one input reads the plain value the form saves' {
    BeforeDiscovery {
        $Root = Split-Path -Parent (Split-Path -Parent (Split-Path -Parent $PSCommandPath))
        # Matched by name, not by path: file names differ in casing from alerts.json, which matters on Linux
        $Files = @{}
        Get-ChildItem (Join-Path $Root 'Modules/CIPPAlerts/Public/Alerts') -Filter '*.ps1' | ForEach-Object { $Files[$_.BaseName] = $_.FullName }
        $SingleInput = Get-Content (Join-Path $Root 'Config/alerts.json') -Raw | ConvertFrom-Json |
            Where-Object { $_.requiresInput -and -not $_.multipleInput } |
            ForEach-Object { @{ Name = $_.name; File = $Files["Get-CIPPAlert$($_.name)"] } }
    }

    It '<Name> uses $InputValue itself, not only a property of it' -ForEach $SingleInput {
        $Ast = [System.Management.Automation.Language.Parser]::ParseFile($File, [ref]$null, [ref]$null)
        $PlainReads = $Ast.FindAll({ param($Node)
                $Node -is [System.Management.Automation.Language.VariableExpressionAst] -and $Node.VariablePath.UserPath -eq 'InputValue' -and
                $Node.Parent -isnot [System.Management.Automation.Language.ParameterAst] -and
                -not ($Node.Parent -is [System.Management.Automation.Language.MemberExpressionAst] -and $Node.Parent.Expression -eq $Node) -and
                -not ($Node.Parent -is [System.Management.Automation.Language.BinaryExpressionAst] -and $Node.Parent.Operator -eq 'Is')
            }, $true)
        $PlainReads.Count | Should -BeGreaterThan 0
    }
}
