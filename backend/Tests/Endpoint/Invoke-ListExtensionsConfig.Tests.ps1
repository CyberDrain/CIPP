BeforeAll {
    class HttpResponseContext {
        [int]$StatusCode
        [object]$Body
    }
    $accelerators = [PowerShell].Assembly.GetType('System.Management.Automation.TypeAccelerators')
    if (-not ([System.Management.Automation.PSTypeName]'HttpStatusCode').Type) {
        $accelerators::Add('HttpStatusCode', [System.Net.HttpStatusCode])
    }
    function Get-CIPPTable { @{} }
    # Like the real wrapper, a storage error is written, not thrown, so it only stops a caller that asks for that.
    function Get-CIPPAzDataTableEntity {
        [CmdletBinding()]
        param()
        if ($script:ReadError) { Write-Error -Exception $script:ReadError; return }
        $script:StoredRow ?? @{ config = ($script:StoredConfig | ConvertTo-Json -Depth 10 -Compress) }
    }
    function Get-HaloTicketType { throw 'HaloPSA is unreachable' }
    function Get-CippException { param($Exception) @{ NormalizedError = $Exception.Exception.Message } }
    . "$PSScriptRoot/../../Modules/CIPPCore/Public/Get-CippErrorStatusCode.ps1"
    function Get-CIPPFeatureFlag { @{ Enabled = $false } }
    . "$PSScriptRoot/../../Modules/CIPPHTTP/Public/Entrypoints/HTTP Functions/CIPP/Extensions/Invoke-ListExtensionsConfig.ps1"
}

Describe 'Invoke-ListExtensionsConfig' {
    BeforeEach {
        $script:ReadError = $null
        $script:StoredRow = $null
    }

    It 'returns a marker instead of every password field the settings form has' {
        $Extensions = Get-Content -LiteralPath "$PSScriptRoot/../../../frontend/src/data/Extensions.json" -Raw | ConvertFrom-Json
        # Pax8.clientId is an identifier shown masked, not a secret; API keys are never stored in the settings row.
        $Names = @($Extensions.SettingOptions | Where-Object { $_.type -eq 'password' -and $_.name -ne 'Pax8.clientId' -and $_.name -notlike '*.APIKey' } | ForEach-Object name | Select-Object -Unique)
        $script:StoredConfig = @{}
        foreach ($Name in $Names) {
            $Extension, $Field = $Name -split '\.'
            $script:StoredConfig[$Extension] = @{ Enabled = $true; $Field = 'placeholder-value-1' }
        }

        $Response = Invoke-ListExtensionsConfig -Request @{} 6>&1

        ($Response | ConvertTo-Json -Depth 10) | Should -Not -Match 'placeholder-value-1'
        foreach ($Name in $Names) {
            $Extension, $Field = $Name -split '\.'
            @($Response)[-1].Body.$Extension.$Field | Should -Be 'SentToKeyVault' -Because $Name
        }
        $Names.Count | Should -BeGreaterThan 2
    }

    It 'leaves a value that was never set empty' {
        $script:StoredConfig = @{ PWPush = @{ Enabled = $true; DefaultPassphrase = '' } }

        (Invoke-ListExtensionsConfig -Request @{}).Body.PWPush.DefaultPassphrase | Should -BeNullOrEmpty
    }

    It 'reports a failed read as an error, so the settings page cannot save an empty form over the stored settings' {
        $script:ReadError = [System.IO.IOException]::new('storage is unreachable')

        $Response = Invoke-ListExtensionsConfig -Request @{} -ErrorAction SilentlyContinue

        $Response.StatusCode | Should -Be 500
        $Response.Body.Results | Should -BeLike '*storage is unreachable*'
    }

    It 'reports stored settings that are not valid JSON as an error' {
        $script:StoredRow = @{ config = '{"Hudu":{"Enabled":true,' }

        $Response = Invoke-ListExtensionsConfig -Request @{}

        $Response.StatusCode | Should -Be 500
        $Response.Body.Results | Should -BeLike '*not valid JSON*'
    }

    It 'still returns the settings when the HaloPSA ticket type cannot be looked up' {
        $script:StoredConfig = @{ HaloPSA = @{ Enabled = $true; TicketType = 12 }; Sherweb = @{ SubscriptionKey = 'placeholder-value-1' } }

        $Response = Invoke-ListExtensionsConfig -Request @{}

        $Response.StatusCode | Should -Be 200
        $Response.Body.HaloPSA.TicketType | Should -Be 12
        $Response.Body.Sherweb.SubscriptionKey | Should -Be 'SentToKeyVault'
    }

    It 'answers 200 with an empty config when settings were never saved' {
        $script:StoredRow = @()

        $Response = Invoke-ListExtensionsConfig -Request @{}

        $Response.StatusCode | Should -Be 200
        $Response.Body.Count | Should -Be 0
    }
}
