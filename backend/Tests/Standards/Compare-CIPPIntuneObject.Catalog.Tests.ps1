# Pester tests for the Catalog branch of Compare-CIPPIntuneObject and the definition index
# behind it.
#
# Regression under test: the Catalog branch read and parsed Config/intuneCollection.json - 18MB,
# ~18,000 definitions - on every call, which is once per Intune template, per tenant. Each parse
# retained several hundred MB of managed heap, and eight background workers comparing concurrently
# cleared the container's 2,398MB DOTNET_GCHeapHardLimit. The comparison then died with an
# OutOfMemoryException that Invoke-CIPPStandardIntuneTemplate caught and reported to the technician
# as drift ("Comparison failed: Exception of type 'System.OutOfMemoryException' was thrown.").
#
# Get-CIPPIntuneDefinitionIndex now projects the two things a comparison actually uses - the
# display name and the id -> display name option map - once per process. These tests pin the
# caching, the invalidation, and the label resolution the option lookup replaced.

BeforeAll {
    $RepoRoot = Split-Path -Parent (Split-Path -Parent (Split-Path -Parent $PSCommandPath))
    . (Join-Path $RepoRoot 'Modules/CIPPCore/Public/Get-CIPPIntuneDefinitionIndex.ps1')
    . (Join-Path $RepoRoot 'Modules/CIPPCore/Public/Compare-CIPPIntuneObject.ps1')

    # Point CIPPRootPath at a throwaway tree holding a small stand-in collection, so these tests do
    # not depend on the shipped 18MB file. The target path is built with the same expression the
    # function reads with, and the parent is derived from that string, so the test and the function
    # agree on where the file lives on both Windows and Linux.
    $script:FakeRoot = Join-Path ([System.IO.Path]::GetTempPath()) "cipp-defidx-$([guid]::NewGuid())"
    # Join-Path, not an interpolated backslash: the collection is written below with
    # [System.IO.File]::WriteAllText, which takes the path literally on Linux instead of
    # normalising '\' the way PowerShell's provider does. Building it by hand put the fixture at a
    # filename containing backslashes while the function looked in the real directory, so every
    # test here failed on macOS and in Linux CI.
    $script:CollectionPath = Join-Path $script:FakeRoot 'Config/intuneCollection.json'
    New-Item -ItemType Directory -Path (Split-Path -Parent $script:CollectionPath) -Force | Out-Null
    $env:CIPPRootPath = $script:FakeRoot

    function Set-FakeCollection {
        param([string]$ToggleLabel = 'Toggle Setting', [string]$OnLabel = 'On')
        $Collection = @(
            @{ id = 'setting_toggle'; displayName = $ToggleLabel; description = 'x' * 200; categoryName = 'Defender'
                options = @(@{ id = 'setting_toggle_0'; displayName = 'Off' }, @{ id = 'setting_toggle_1'; displayName = $OnLabel })
            }
            @{ id = 'setting_plain'; displayName = 'Plain Setting'; helpText = 'y' * 200 }
            @{ id = 'setting_multi'; displayName = 'Multi Setting'; categoryName = 'Defender'
                options = @(@{ id = 'setting_multi_a'; displayName = 'Alpha' }, @{ id = 'setting_multi_b'; displayName = 'Bravo' })
            }
        )
        [System.IO.File]::WriteAllText($script:CollectionPath, ($Collection | ConvertTo-Json -Depth 10 -Compress))
        # The cache is keyed on length and last write time; clear it so each test starts honest.
        Remove-Variable -Name CIPPIntuneDefinitionIndex, CIPPIntuneDefinitionIndexStamp -Scope Script -ErrorAction SilentlyContinue
    }

    function New-CatalogSetting {
        param($DefinitionId, $Type, $Value)
        switch ($Type) {
            'choice' { @{ settingInstance = @{ '@odata.type' = '#microsoft.graph.deviceManagementConfigurationChoiceSettingInstance'
                        settingDefinitionId = $DefinitionId; choiceSettingValue = @{ value = $Value; children = @() } } } }
            'simple' { @{ settingInstance = @{ '@odata.type' = '#microsoft.graph.deviceManagementConfigurationSimpleSettingInstance'
                        settingDefinitionId = $DefinitionId; simpleSettingValue = @{ value = $Value } } } }
            'choiceCollection' { @{ settingInstance = @{ '@odata.type' = '#microsoft.graph.deviceManagementConfigurationChoiceSettingCollectionInstance'
                        settingDefinitionId = $DefinitionId; choiceSettingCollectionValue = @($Value | ForEach-Object { @{ value = $_ } }) } } }
        }
    }

    function New-CatalogPolicy {
        param([object[]]$Settings)
        [pscustomobject]@{ settings = @($Settings) }
    }
}

AfterAll {
    Remove-Item -LiteralPath $script:FakeRoot -Recurse -Force -ErrorAction SilentlyContinue
}

Describe 'Get-CIPPIntuneDefinitionIndex' {
    BeforeEach { Set-FakeCollection }

    It 'indexes every definition by id' {
        $Index = Get-CIPPIntuneDefinitionIndex
        $Index.Count | Should -Be 3
        $Index['setting_plain'].displayName | Should -Be 'Plain Setting'
    }

    It 'projects options as an id -> display name map' {
        $Index = Get-CIPPIntuneDefinitionIndex
        $Index['setting_toggle'].options['setting_toggle_1'] | Should -Be 'On'
        $Index['setting_toggle'].options['setting_toggle_0'] | Should -Be 'Off'
    }

    It 'projects categoryName with one shared string per category' {
        $Index = Get-CIPPIntuneDefinitionIndex
        $Index['setting_toggle'].categoryName | Should -Be 'Defender'
        [object]::ReferenceEquals($Index['setting_toggle'].categoryName, $Index['setting_multi'].categoryName) | Should -BeTrue
        $Index['setting_plain'].categoryName | Should -BeNullOrEmpty
    }

    It 'leaves options null for definitions that carry none' {
        (Get-CIPPIntuneDefinitionIndex)['setting_plain'].options | Should -BeNullOrEmpty
    }

    It 'matches ids case-insensitively, the way the -eq comparisons it replaced did' {
        (Get-CIPPIntuneDefinitionIndex)['SETTING_TOGGLE'].displayName | Should -Be 'Toggle Setting'
    }

    It 'returns null for a missing key rather than throwing' {
        { (Get-CIPPIntuneDefinitionIndex)['not_a_real_definition'] } | Should -Not -Throw
        (Get-CIPPIntuneDefinitionIndex)['not_a_real_definition'] | Should -BeNullOrEmpty
    }

    It 'hands back the same instance on a second call instead of reparsing' {
        $First = Get-CIPPIntuneDefinitionIndex
        $Second = Get-CIPPIntuneDefinitionIndex
        [object]::ReferenceEquals($First, $Second) | Should -BeTrue
    }

    It 'rebuilds when the collection on disk changes' {
        (Get-CIPPIntuneDefinitionIndex)['setting_toggle'].displayName | Should -Be 'Toggle Setting'
        Set-FakeCollection -ToggleLabel 'Renamed Toggle Setting'
        (Get-CIPPIntuneDefinitionIndex)['setting_toggle'].displayName | Should -Be 'Renamed Toggle Setting'
    }

    It 'returns null when the collection is missing instead of throwing' {
        $env:CIPPRootPath = Join-Path ([System.IO.Path]::GetTempPath()) "cipp-defidx-absent-$([guid]::NewGuid())"
        Remove-Variable -Name CIPPIntuneDefinitionIndex, CIPPIntuneDefinitionIndexStamp -Scope Script -ErrorAction SilentlyContinue
        try {
            Get-CIPPIntuneDefinitionIndex | Should -BeNullOrEmpty
        } finally {
            $env:CIPPRootPath = $script:FakeRoot
        }
    }
}

Describe 'Compare-CIPPIntuneObject -CompareType Catalog' {
    BeforeEach { Set-FakeCollection }

    It 'reports no drift when the policies match' {
        $Policy = New-CatalogPolicy @((New-CatalogSetting -DefinitionId 'setting_toggle' -Type 'choice' -Value 'setting_toggle_1'))
        Compare-CIPPIntuneObject -ReferenceObject $Policy -DifferenceObject $Policy -CompareType 'Catalog' | Should -BeNullOrEmpty
    }

    It 'renders choice values as their friendly option labels on both sides' {
        $Ref = New-CatalogPolicy @((New-CatalogSetting -DefinitionId 'setting_toggle' -Type 'choice' -Value 'setting_toggle_1'))
        $Diff = New-CatalogPolicy @((New-CatalogSetting -DefinitionId 'setting_toggle' -Type 'choice' -Value 'setting_toggle_0'))

        $Result = @(Compare-CIPPIntuneObject -ReferenceObject $Ref -DifferenceObject $Diff -CompareType 'Catalog')
        $Result.Count | Should -Be 1
        $Result[0].Property | Should -Be 'Toggle Setting'
        $Result[0].ExpectedValue | Should -Be 'On'
        $Result[0].ReceivedValue | Should -Be 'Off'
    }

    It 'resolves every member of a choice collection and sorts the rendered list' {
        $Ref = New-CatalogPolicy @((New-CatalogSetting -DefinitionId 'setting_multi' -Type 'choiceCollection' -Value @('setting_multi_b', 'setting_multi_a')))
        $Diff = New-CatalogPolicy @((New-CatalogSetting -DefinitionId 'setting_multi' -Type 'choiceCollection' -Value @('setting_multi_a')))

        $Result = @(Compare-CIPPIntuneObject -ReferenceObject $Ref -DifferenceObject $Diff -CompareType 'Catalog')
        $Result[0].ExpectedValue | Should -Be 'Alpha, Bravo'
        $Result[0].ReceivedValue | Should -Be 'Alpha'
    }

    It 'keeps the raw value when it matches no option' {
        $Ref = New-CatalogPolicy @((New-CatalogSetting -DefinitionId 'setting_toggle' -Type 'choice' -Value 'value_with_no_option'))
        $Diff = New-CatalogPolicy @((New-CatalogSetting -DefinitionId 'setting_toggle' -Type 'choice' -Value 'setting_toggle_1'))

        $Result = @(Compare-CIPPIntuneObject -ReferenceObject $Ref -DifferenceObject $Diff -CompareType 'Catalog')
        $Result[0].ExpectedValue | Should -Be 'value_with_no_option'
        $Result[0].ReceivedValue | Should -Be 'On'
    }

    It 'falls back to the setting id when the definition is not in the collection' {
        $Ref = New-CatalogPolicy @((New-CatalogSetting -DefinitionId 'setting_not_shipped' -Type 'simple' -Value '1'))
        $Diff = New-CatalogPolicy @((New-CatalogSetting -DefinitionId 'setting_not_shipped' -Type 'simple' -Value '2'))

        $Result = @(Compare-CIPPIntuneObject -ReferenceObject $Ref -DifferenceObject $Diff -CompareType 'Catalog')
        $Result[0].Property | Should -Be 'setting_not_shipped'
        $Result[0].ExpectedValue | Should -Be '1'
        $Result[0].ReceivedValue | Should -Be '2'
    }

    It 'flags a setting present on only one side' {
        $Ref = New-CatalogPolicy @(
            (New-CatalogSetting -DefinitionId 'setting_toggle' -Type 'choice' -Value 'setting_toggle_1'),
            (New-CatalogSetting -DefinitionId 'setting_plain' -Type 'simple' -Value '300')
        )
        $Diff = New-CatalogPolicy @((New-CatalogSetting -DefinitionId 'setting_toggle' -Type 'choice' -Value 'setting_toggle_1'))

        $Result = @(Compare-CIPPIntuneObject -ReferenceObject $Ref -DifferenceObject $Diff -CompareType 'Catalog')
        $Result.Count | Should -Be 1
        $Result[0].Property | Should -Be 'Plain Setting'
        $Result[0].ExpectedValue | Should -Be '300'
        $Result[0].ReceivedValue | Should -BeNullOrEmpty
    }

    Context 'simple values that PowerShell treats as false' {
        BeforeAll {
            # From JSON, the shape callers pass. A $null ValueJson leaves the setting out of the policy.
            function New-SimplePolicyFromJson {
                param($ValueJson)
                $Settings = if ($null -ne $ValueJson) {
                    '{"settingInstance":{"@odata.type":"#microsoft.graph.deviceManagementConfigurationSimpleSettingInstance","settingDefinitionId":"setting_plain","simpleSettingValue":' + $ValueJson + '}}'
                }
                '{"settings":[' + $Settings + ']}' | ConvertFrom-Json
            }
        }

        It 'shows <Name> on one row' -ForEach @(
            @{ Name = 'an expected 0 against 30'; Ref = '{"value":0}'; Diff = '{"value":30}'; Row = '[0,30]' }
            @{ Name = 'a current 0 against 30'; Ref = '{"value":30}'; Diff = '{"value":0}'; Row = '[30,0]' }
            @{ Name = 'an expected 0 against a missing setting'; Ref = '{"value":0}'; Diff = $null; Row = '[0,null]' }
            @{ Name = 'a current 0 against a missing setting'; Ref = $null; Diff = '{"value":0}'; Row = '[null,0]' }
            @{ Name = 'an expected false against true'; Ref = '{"value":false}'; Diff = '{"value":true}'; Row = '[false,true]' }
            @{ Name = 'a current false against true'; Ref = '{"value":true}'; Diff = '{"value":false}'; Row = '[true,false]' }
        ) {
            $Result = @(Compare-CIPPIntuneObject -ReferenceObject (New-SimplePolicyFromJson $Ref) -DifferenceObject (New-SimplePolicyFromJson $Diff) -CompareType 'Catalog')
            $Result.Count | Should -Be 1
            $Result[0].Property | Should -Be 'Plain Setting'
            # Compared as JSON because -Be treats 0 and $false as equal.
            ConvertTo-Json -Compress -InputObject @($Result[0].ExpectedValue, $Result[0].ReceivedValue) | Should -Be $Row
        }

        # Intune can return a blank text field with no value at all, so blank and unset must keep matching.
        It 'reports no drift for <Name>' -ForEach @(
            @{ Name = '0 on both sides'; Ref = '{"value":0}'; Diff = '{"value":0}' }
            @{ Name = 'false on both sides'; Ref = '{"value":false}'; Diff = '{"value":false}' }
            @{ Name = 'a blank string on both sides'; Ref = '{"value":""}'; Diff = '{"value":""}' }
            @{ Name = 'a blank string against an unset value'; Ref = '{"value":""}'; Diff = '{"@odata.type":"#microsoft.graph.deviceManagementConfigurationStringSettingValue"}' }
            @{ Name = 'an unset value against a blank string'; Ref = '{"value":null}'; Diff = '{"value":""}' }
        ) {
            Compare-CIPPIntuneObject -ReferenceObject (New-SimplePolicyFromJson $Ref) -DifferenceObject (New-SimplePolicyFromJson $Diff) -CompareType 'Catalog' | Should -BeNullOrEmpty
        }

        It 'still reports a blank string against a missing setting as unresolved' {
            $Result = @(Compare-CIPPIntuneObject -ReferenceObject (New-SimplePolicyFromJson '{"value":""}') -DifferenceObject (New-SimplePolicyFromJson $null) -CompareType 'Catalog')
            $Result.Count | Should -Be 1
            $Result[0].ExpectedValue | Should -Be 'This setting could not be resolved'
        }
    }

    Context 'groups with several entries, such as firewall rules' {
        BeforeAll {
            # The definitions are not in the stand-in collection, so rows carry the setting ids.
            function New-GroupInstance {
                param([string]$Id, [object[]]$Entries)
                @{ '@odata.type' = '#microsoft.graph.deviceManagementConfigurationGroupSettingCollectionInstance'; settingDefinitionId = $Id
                    groupSettingCollectionValue = @(foreach ($Entry in $Entries) { @{ children = @($Entry) } })
                }
            }
            function New-Child {
                param([string]$Id, $Value)
                @{ '@odata.type' = '#microsoft.graph.deviceManagementConfigurationSimpleSettingInstance'; settingDefinitionId = $Id; simpleSettingValue = @{ value = $Value } }
            }
            # Each rule is 'name|direction|port'; a rule without a port leaves that setting out.
            function New-RulePolicy {
                param([string[]]$Rules)
                $Entries = @(foreach ($Rule in $Rules) {
                    $Name, $Direction, $Port = $Rule -split '\|'
                    , @((New-Child 'rule_name' $Name), (New-Child 'rule_direction' $Direction), $(if ($Port) { New-Child 'rule_port' $Port }))
                    })
                New-CatalogPolicy @(@{ settingInstance = New-GroupInstance 'rule' $Entries }) | ConvertTo-Json -Depth 20 | ConvertFrom-Json
            }
            # Entries without a name, one level down: an outer group with one entry holds the repeated group.
            function New-NestedPolicy {
                param([string[]]$Teams)
                $Entries = @(foreach ($Team in $Teams) { , @(New-Child 'item_team' $Team) })
                New-CatalogPolicy @(@{ settingInstance = New-GroupInstance 'outer' @(, @(New-GroupInstance 'item' $Entries)) }) | ConvertTo-Json -Depth 20 | ConvertFrom-Json
            }
            function Get-Rows {
                param($Reference, $Difference)
                @(Compare-CIPPIntuneObject -ReferenceObject $Reference -DifferenceObject $Difference -CompareType 'Catalog' | ForEach-Object { '{0}: {1} -> {2}' -f $_.Property, $_.ExpectedValue, $_.ReceivedValue })
            }
            $script:Rules = 'Rule 1|in|80', 'Rule 2|in|443', 'Rule 3|out|25'
        }

        It 'reports <Name>' -ForEach @(
            @{ Name = 'a change in the first rule'; Live = 'Rule 1|out|80', 'Rule 2|in|443', 'Rule 3|out|25'; Rows = 'rule_direction: Rule 1: in -> Rule 1: out' }
            @{ Name = 'a change in the last rule'; Live = 'Rule 1|in|80', 'Rule 2|in|443', 'Rule 3|out|26'; Rows = 'rule_port: Rule 3: 25 -> Rule 3: 26' }
            @{ Name = 'the same setting changed in two rules on one row'; Live = 'Rule 1|in|81', 'Rule 2|in|444', 'Rule 3|out|25'; Rows = 'rule_port: Rule 1: 80; Rule 2: 443 -> Rule 1: 81; Rule 2: 444' }
            @{ Name = 'values swapped between two rules'; Live = 'Rule 1|out|80', 'Rule 2|in|443', 'Rule 3|in|25'; Rows = 'rule_direction: Rule 1: in; Rule 3: out -> Rule 1: out; Rule 3: in' }
            @{ Name = 'a setting removed from one rule'; Live = 'Rule 1|in', 'Rule 2|in|443', 'Rule 3|out|25'; Rows = 'rule_port: Rule 1: 80 -> ' }
            @{ Name = 'every deleted rule but the last'; Live = @('Rule 3|out|25'); Rows = 'rule_name: Rule 1; Rule 2 -> ' }
            @{ Name = 'an added rule'; Live = 'Rule 0|in|1', 'Rule 1|in|80', 'Rule 2|in|443', 'Rule 3|out|25'; Rows = 'rule_name:  -> Rule 0' }
            @{ Name = 'a renamed rule'; Live = 'Rule X|in|80', 'Rule 2|in|443', 'Rule 3|out|25'; Rows = 'rule_name: Rule 1 -> Rule X' }
        ) {
            Get-Rows (New-RulePolicy $script:Rules) (New-RulePolicy $Live) | Should -Be @($Rows)
        }

        It 'ignores the order of the rules' {
            Get-Rows (New-RulePolicy $script:Rules) (New-RulePolicy $script:Rules[2, 0, 1]) | Should -BeNullOrEmpty
        }

        It 'counts rules that share a name' {
            $Reference = New-RulePolicy 'Same|in|80', 'Same|in|443'
            Get-Rows $Reference (New-RulePolicy 'Same|in|443', 'Same|in|80') | Should -BeNullOrEmpty
            Get-Rows $Reference (New-RulePolicy @('Same|in|443')) | Should -Be 'rule_name: Same -> '
        }

        It 'gives a changed entry the partner that fits it best, not the first one free' {
            # Without a name, so only the settings can tell the entries apart: 'app|a|b|c'.
            function New-AppPolicy {
                param([string[]]$Apps)
                $Entries = @(foreach ($App in $Apps) {
                        $Id, $A, $B, $C = $App -split '\|'
                        , @((New-Child 'item_id' $Id), (New-Child 'item_a' $A), (New-Child 'item_b' $B), (New-Child 'item_c' $C))
                    })
                New-CatalogPolicy @(@{ settingInstance = New-GroupInstance 'item' $Entries }) | ConvertTo-Json -Depth 20 | ConvertFrom-Json
            }
            $Rows = Get-Rows (New-AppPolicy 'com.a|on|on|on', 'com.b|on|on|on') (New-AppPolicy 'com.a|off|off|off', 'com.b|on|on|off')
            $Rows | Should -Be @('item_a: on -> off', 'item_b: on -> off', 'item_c: on; on -> off; off')
        }

        It 'treats nested entries as equal when they differ in <Name> only' -ForEach @(
            @{ Name = 'case'; Live = @(@('a.org', 'b.org'), @('B.org', 'a.org')) }
            @{ Name = 'Unicode form'; Live = @(@("A.org`u{200B}", 'B.org'), @('B.org', "`u{200B}A.org")) }
        ) {
            function New-DnsPolicy {
                param([object[]]$Rules)
                $Entries = @(foreach ($Rule in $Rules) {
                        , @((New-Child 'dns_action' 'Evaluate'), (New-GroupInstance 'param' @(
                                    , @((New-Child 'param_domain' $Rule[0]), (New-Child 'param_action' 'Connect'))
                                    , @((New-Child 'param_domain' $Rule[1]), (New-Child 'param_action' 'Never'))
                                )))
                    })
                New-CatalogPolicy @(@{ settingInstance = New-GroupInstance 'dns' $Entries }) | ConvertTo-Json -Depth 20 | ConvertFrom-Json
            }
            $Reference = New-DnsPolicy @(@('A.org', 'B.org'), @('B.org', 'A.org'))
            Get-Rows $Reference (New-DnsPolicy $Live) | Should -BeNullOrEmpty
            Get-Rows $Reference (New-DnsPolicy @(@('A.org', 'B.org'), @('B.org', 'C.org'))) | Should -Be 'param_domain: A.org -> C.org'
        }

        It 'cancels an unchanged rule that holds all settings of another rule' {
            Get-Rows (New-RulePolicy 'App|in', 'App|in|80') (New-RulePolicy 'App|in', 'App|in|443') | Should -Be 'rule_port: App: 80 -> App: 443'
            Get-Rows (New-RulePolicy 'App|in', 'App|in|80') (New-RulePolicy 'App|in', 'App|out|80') | Should -Be 'rule_direction: App: in -> App: out'
        }

        It 'reports all rules when the policy has none' {
            Get-Rows (New-RulePolicy $script:Rules) ([pscustomobject]@{ settings = @() }) | Should -Be 'rule_name: Rule 1; Rule 2; Rule 3 -> '
        }

        It 'compares entries without a name on their content' {
            $Reference = New-NestedPolicy 'A', 'B', 'C'
            Get-Rows $Reference (New-NestedPolicy 'C', 'A', 'B') | Should -BeNullOrEmpty
            Get-Rows $Reference (New-NestedPolicy 'X', 'B', 'C') | Should -Be 'item_team: A -> X'
            Get-Rows $Reference (New-NestedPolicy @('C')) | Should -Be 'item_team: A; B -> '
        }

        It 'names the rule that holds a changed entry of a group inside it' {
            $New = {
                param([string[]]$FirstRuleTeams)
                $Entries = foreach ($Teams in $FirstRuleTeams, @('A', 'B')) {
                    , @((New-Child 'rule_name' "Rule $((++$Number))"), (New-GroupInstance 'item' @(foreach ($Team in $Teams) { , @(New-Child 'item_team' $Team) })))
                }
                New-CatalogPolicy @(@{ settingInstance = New-GroupInstance 'rule' $Entries }) | ConvertTo-Json -Depth 20 | ConvertFrom-Json
            }
            Get-Rows (& $New 'A', 'B') (& $New 'B', 'A') | Should -BeNullOrEmpty
            Get-Rows (& $New 'A', 'B') (& $New 'X', 'B') | Should -Be 'item_team: Rule 1: A -> Rule 1: X'
        }

        It 'reports a setting that moved between two entries of a group inside a rule' {
            $New = {
                param([object[]]$Items)
                $Entries = @(foreach ($Name in 'Rule 1', 'Rule 2') {
                        , @((New-Child 'rule_name' $Name), (New-GroupInstance 'item' @(foreach ($Item in $Items) { , @(foreach ($Id in $Item) { New-Child "item_$Id" 'on' }) })))
                    })
                New-CatalogPolicy @(@{ settingInstance = New-GroupInstance 'rule' $Entries }) | ConvertTo-Json -Depth 20 | ConvertFrom-Json
            }
            Get-Rows (& $New @(@('a', 'b'), @('c'))) (& $New @(@('a'), @('b', 'c'))) | Should -Not -BeNullOrEmpty
        }

        It 'gives the same rows for changed rules that share a name, whatever their order' {
            $Reference = New-RulePolicy 'Same|in|80', 'Same|out|443'
            $Rows = Get-Rows $Reference (New-RulePolicy 'Same|in|81', 'Same|out|444')
            $Rows | Should -Be 'rule_port: Same: 80; Same: 443 -> Same: 81; Same: 444'
            Get-Rows $Reference (New-RulePolicy 'Same|out|444', 'Same|in|81') | Should -Be $Rows
        }

        It 'lists every added rule when one is named after a dictionary member' {
            Get-Rows (New-RulePolicy $script:Rules) (New-RulePolicy ($script:Rules + 'Values|in|1', 'X|in|2')) | Should -Be 'rule_name:  -> Values; X'
        }

        It 'matches names that only differ by an invisible character' {
            Get-Rows (New-RulePolicy $script:Rules) (New-RulePolicy "Rule 1`u{200B}|in|80", $script:Rules[1], $script:Rules[2]) | Should -BeNullOrEmpty
        }

        It 'pairs entries without a name with the most similar one' {
            $New = {
                param([string[]]$Items)
                $Entries = @(foreach ($Item in $Items) { $App, $Cellular, $Roaming = $Item -split '\|'; , @((New-Child 'app_cellular' $Cellular), (New-Child 'app_id' $App), (New-Child 'app_roaming' $Roaming)) })
                New-CatalogPolicy @(@{ settingInstance = New-GroupInstance 'app' $Entries }) | ConvertTo-Json -Depth 20 | ConvertFrom-Json
            }
            Get-Rows (& $New 'com.a|yes|yes', 'com.b|no|yes') (& $New 'com.a|no|no', 'com.b|no|no') | Should -Be 'app_cellular: yes -> no', 'app_roaming: yes; yes -> no; no'
        }

        # Intune returns a token that differs per tenant instead of the secret.
        It 'compares only the presence of a secret' {
            $New = {
                param([hashtable[]]$Items)
                $Entries = @(foreach ($Item in $Items) {
                        , @((New-Child 'item_name' $Item.Name), $(if ($null -ne $Item.Secret) {
                                    $Child = New-Child 'item_password' $Item.Secret
                                    $Child.simpleSettingValue['@odata.type'] = '#microsoft.graph.deviceManagementConfigurationSecretSettingValue'
                                    $Child
                                }))
                    })
                New-CatalogPolicy @(@{ settingInstance = New-GroupInstance 'item' $Entries }) | ConvertTo-Json -Depth 20 | ConvertFrom-Json
            }
            $Reference = & $New @{ Name = 'A'; Secret = 'token-1' }, @{ Name = 'B'; Secret = 'token-2' }
            Get-Rows $Reference (& $New @{ Name = 'B'; Secret = 'token-3' }, @{ Name = 'A'; Secret = 'token-4' }) | Should -BeNullOrEmpty
            Get-Rows $Reference (& $New @{ Name = 'A'; Secret = '' }, @{ Name = 'B'; Secret = 'token-3' }) | Should -Be 'item_password: A: (secret) -> A: '
            Get-Rows $Reference (& $New @{ Name = 'A' }, @{ Name = 'B'; Secret = 'token-3' }) | Should -Be 'item_password: A: (secret) -> '
        }

        It 'compares only the presence of secrets in a list' {
            $New = {
                param([string]$Token)
                $Entries = @(foreach ($Name in 'A', 'B') {
                        , @((New-Child 'item_name' $Name), @{ '@odata.type' = '#microsoft.graph.deviceManagementConfigurationSimpleSettingCollectionInstance'; settingDefinitionId = 'item_keys'
                                simpleSettingCollectionValue = @(@{ '@odata.type' = '#microsoft.graph.deviceManagementConfigurationSecretSettingValue'; value = $Token })
                            })
                    })
                New-CatalogPolicy @(@{ settingInstance = New-GroupInstance 'item' $Entries }) | ConvertTo-Json -Depth 20 | ConvertFrom-Json
            }
            Get-Rows (& $New 'token-1') (& $New 'token-2') | Should -BeNullOrEmpty
        }

        It 'shows option names and sorted lists inside a rule' {
            $New = {
                param($Toggle, [string[]]$Ports)
                $Entries = @(foreach ($Name in 'Rule 1', 'Rule 2') {
                        , @(
                            (New-Child 'rule_name' $Name)
                            (New-CatalogSetting -DefinitionId 'setting_toggle' -Type 'choice' -Value $(if ($Name -eq 'Rule 1') { $Toggle } else { 'setting_toggle_0' })).settingInstance
                            @{ '@odata.type' = '#microsoft.graph.deviceManagementConfigurationSimpleSettingCollectionInstance'; settingDefinitionId = 'rule_ports'
                                simpleSettingCollectionValue = @(foreach ($Port in $(if ($Name -eq 'Rule 1') { $Ports } else { '1' })) { @{ value = $Port } })
                            }
                        )
                    })
                New-CatalogPolicy @(@{ settingInstance = New-GroupInstance 'rule' $Entries }) | ConvertTo-Json -Depth 20 | ConvertFrom-Json
            }
            $Reference = & $New 'setting_toggle_1' '443', '80'
            Get-Rows $Reference (& $New 'setting_toggle_1' '80', '443') | Should -BeNullOrEmpty
            Get-Rows $Reference (& $New 'setting_toggle_0' '80', '25') | Should -Be 'rule_ports: Rule 1: 443, 80 -> Rule 1: 25, 80', 'Toggle Setting: Rule 1: On -> Rule 1: Off'
        }

        It 'keeps the plain values when both sides have one entry' {
            Get-Rows (New-RulePolicy @('Rule 1|in|80')) (New-RulePolicy @('Rule 1|out|80')) | Should -Be 'rule_direction: in -> out'
        }
    }

    It 'does not reparse the collection once it is cached' {
        $Policy = New-CatalogPolicy @((New-CatalogSetting -DefinitionId 'setting_toggle' -Type 'choice' -Value 'setting_toggle_1'))
        Compare-CIPPIntuneObject -ReferenceObject $Policy -DifferenceObject $Policy -CompareType 'Catalog' | Out-Null

        # Deleting the file mid-run proves the second comparison never went back to disk.
        Remove-Item -LiteralPath $script:CollectionPath -Force
        try {
            $Diff = New-CatalogPolicy @((New-CatalogSetting -DefinitionId 'setting_toggle' -Type 'choice' -Value 'setting_toggle_0'))
            $Result = @(Compare-CIPPIntuneObject -ReferenceObject $Policy -DifferenceObject $Diff -CompareType 'Catalog')
            $Result[0].ExpectedValue | Should -Be 'On'
            $Result[0].ReceivedValue | Should -Be 'Off'
        } finally {
            Set-FakeCollection
        }
    }
}
