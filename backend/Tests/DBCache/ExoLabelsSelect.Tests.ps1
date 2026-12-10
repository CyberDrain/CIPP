# The ExoLabels collector projects Get-Label and Get-LabelPolicy with -Select. A field a reader needs but the projection
# omits comes back $null with no error, so both lists must carry every field the readers of ExoLabels and ExoLabelPolicies use.

BeforeAll {
    $RepoRoot = Split-Path -Parent (Split-Path -Parent (Split-Path -Parent $PSCommandPath))
    . (Join-Path $RepoRoot 'Modules/CIPPDB/Public/DBCache/Set-CIPPDBCacheExoLabels.ps1')

    # What the SensitivityLabelPolicyTemplate hook asks the cache for, per type
    $Hook = [System.Management.Automation.Language.Parser]::ParseFile((Join-Path $RepoRoot 'Modules/CIPPBaselines/Public/PrepareHooks/Get-CIPPBaselineSensitivityLabelPolicyTemplateState.ps1'), [ref]$null, [ref]$null)
    $script:HookFields = @{}
    foreach ($Command in $Hook.FindAll({ param($Node) $Node -is [System.Management.Automation.Language.CommandAst] -and $Node.GetCommandName() -eq 'New-CIPPDbRequest' }, $true)) {
        $Elements = @($Command.CommandElements)
        $Type = $null
        for ($i = 1; $i -lt $Elements.Count - 1; $i++) {
            if ($Elements[$i].ParameterName -eq 'Type') { $Type = $Elements[$i + 1].Value }
            if ($Elements[$i].ParameterName -eq 'Fields') { $script:HookFields[$Type] = @($Elements[$i + 1].FindAll({ param($Node) $Node -is [System.Management.Automation.Language.StringConstantExpressionAst] }, $true).Value) }
        }
    }

    $script:Calls = [System.Collections.Generic.List[object]]::new()
    $script:Writes = [System.Collections.Generic.List[string]]::new()
    function Test-CIPPStandardLicense { param($StandardName, $TenantFilter, $Preset, [switch]$SkipLog) $true }
    function Get-Tenants { param($TenantFilter) [pscustomobject]@{ customerId = '00000000-0000-0000-0000-000000000001' } }
    function New-ExoRequest { param($TenantId, $cmdlet, [switch]$Compliance, $Select) $script:Calls.Add([pscustomobject]@{ cmdlet = $cmdlet; Select = @($Select -split ',') }); [pscustomobject]@{ Name = 'x' } }
    function Add-CIPPDbItem { param($TenantFilter, $Type, $Data, [switch]$AddCount, [switch]$ClearOnEmpty) $script:Writes.Add($Type) }
    function Write-LogMessage { param($API, $tenant, $message, $sev, $LogData) }
    function Get-CippException { param($Exception) }

    Set-CIPPDBCacheExoLabels -TenantFilter 'contoso.onmicrosoft.com'
}

Describe 'Set-CIPPDBCacheExoLabels projections' {
    It 'makes the same two Exchange calls and writes both cache types' {
        @($script:Calls.cmdlet) | Should -Be @('Get-Label', 'Get-LabelPolicy')
        @($script:Writes) | Should -Be @('ExoLabels', 'ExoLabelPolicies')
    }

    It 'selects every field the readers of <Type> use' -ForEach @(
        # Earlier readers: the label template hook (Name, DisplayName), ZTNA35003 (DisplayName), CIS_3_3_1 and ZTNA35004 (Name, Type, Enabled, Labels)
        @{ Type = 'ExoLabels'; Cmdlet = 'Get-Label'; Earlier = @('Name', 'DisplayName') }
        @{ Type = 'ExoLabelPolicies'; Cmdlet = 'Get-LabelPolicy'; Earlier = @('Name', 'Type', 'Enabled', 'Labels') }
    ) {
        $Select = @($script:Calls.Where({ $_.cmdlet -eq $Cmdlet })[0].Select)
        $script:HookFields[$Type].Count | Should -BeGreaterThan 4
        foreach ($Field in @($script:HookFields[$Type]; $Earlier)) { $Select | Should -Contain $Field -Because "$Type is read for $Field" }
    }
}
