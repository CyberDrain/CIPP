# The audience presets the Add page offers (frontend/src/data/audiencePresets.json) must be rules the evaluator accepts:
# every section validates for its member type, and every value of a property with a fixed value set is one of them.

BeforeDiscovery {
    $RepoRoot = Split-Path -Parent (Split-Path -Parent (Split-Path -Parent $PSCommandPath))
    $PresetPath = Join-Path (Split-Path -Parent $RepoRoot) 'frontend/src/data/audiencePresets.json'
    $script:Presets = @(Get-Content -Path $PresetPath -Raw | ConvertFrom-Json)
    $script:Sections = foreach ($Preset in $script:Presets) {
        foreach ($Type in 'users', 'devices', 'groups') {
            if ($null -ne $Preset.rules.$Type) { @{ Id = $Preset.id; Type = $Type; Rule = $Preset.rules.$Type } }
        }
    }
}

BeforeAll {
    $RepoRoot = Split-Path -Parent (Split-Path -Parent (Split-Path -Parent $PSCommandPath))
    foreach ($Name in 'Get-CIPPAudiencePropertyCatalog', 'Invoke-CIPPAudienceEvaluation', 'Resolve-CIPPAudienceNode', 'Get-CIPPAudienceGroupMember') {
        . (Join-Path $RepoRoot "Modules/CIPPCore/Public/Baselines/$Name.ps1")
    }
    $script:Catalog = (Get-CIPPAudiencePropertyCatalog).Catalog
    # Discovery-time variables do not reach the run phase, so the presets are read again here.
    $script:PresetList = @(Get-Content -Path (Join-Path (Split-Path -Parent $RepoRoot) 'frontend/src/data/audiencePresets.json') -Raw | ConvertFrom-Json)
    function Get-Condition($Node) {
        if ($null -ne $Node.conditions) { foreach ($Child in $Node.conditions) { Get-Condition $Child } } else { $Node }
    }
}

Describe 'Audience presets' {
    It 'has unique ids, names and at least one rules section each' {
        $script:PresetList.Count | Should -BeGreaterThan 10
        @($script:PresetList.id | Select-Object -Unique).Count | Should -Be $script:PresetList.Count
        @($script:PresetList.name | Select-Object -Unique).Count | Should -Be $script:PresetList.Count
        foreach ($Preset in $script:PresetList) {
            @(foreach ($Type in 'users', 'devices', 'groups') { if ($null -ne $Preset.rules.$Type) { $Type } }).Count | Should -BeGreaterThan 0 -Because $Preset.id
        }
    }

    It '<Id> (<Type>) is a rule the evaluator accepts, with known fixed values' -ForEach $script:Sections {
        { Invoke-CIPPAudienceEvaluation -Rule $Rule -ObjectType $Type -ValidateOnly } | Should -Not -Throw
        foreach ($Condition in Get-Condition $Rule) {
            $Def = $script:Catalog[$Condition.property]
            if (-not $Def.ContainsKey('Values')) { continue }
            $Values = $Def['Values']
            foreach ($Value in @($Condition.value)) { $Values.Contains("$Value") | Should -BeTrue -Because "'$Value' should be a value of $($Condition.property)" }
        }
    }
}
