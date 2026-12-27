BeforeAll {
    $RepoRoot = Split-Path -Parent (Split-Path -Parent (Split-Path -Parent $PSCommandPath))
    Add-Type -Path (Join-Path $RepoRoot 'Shared/CIPPSharp/bin/CIPPSharp.dll')
    function Get-Shape($Value) { if ($Value -is [datetime]) { "DateTime $($Value.Kind) $($Value.ToString('o'))" } else { "$($Value.GetType().Name) $Value" } }
}

Describe 'CippJson.ConvertFromJson matches ConvertFrom-Json for string values' {
    It 'reads <Text> the same way' -ForEach @(
        @{ Text = '2025-05-05' }
        @{ Text = '2025-05-05T05:05' }
        @{ Text = '2025-05-05T05:05Z' }
        @{ Text = '2025-05-05T05:05:05' }
        @{ Text = '2025-05-05T05:05:05Z' }
        @{ Text = '2025-05-05T05:05:05.1234567Z' }
        @{ Text = '2025-05-05T05:05:05+08:00' }
        @{ Text = '2025-05-05 05:05:05' }
        @{ Text = '20250505' }
        @{ Text = '/Date(1700000000000)/' }
        @{ Text = '/Date(1700000000000+0800)/' }
        @{ Text = '/Date(-1000)/' }
        @{ Text = '/Date(abc)/' }
        @{ Text = 'CVE-2025-1234' }
        @{ Text = '1 GB' }
    ) {
        $Json = ConvertTo-Json -InputObject @{ v = $Text } -Compress
        Get-Shape ([CIPP.CippJson]::ConvertFromJson($Json)).v | Should -Be (Get-Shape ($Json | ConvertFrom-Json).v)
    }
}

Describe 'CippJson.ReadStringField matches reading the field off ConvertFromJson' {
    It 'reads <Name> the same way' -ForEach @(
        @{ Name = 'an array of records'; Json = '[{"deviceId":"1","deviceName":"PC-1"},{"deviceName":"pc-1 "},{"deviceName":"A, inc"}]' }
        @{ Name = 'a missing and a null value'; Json = '[{"deviceId":"1"},{"deviceName":null},{"deviceName":"x"}]' }
        @{ Name = 'a single record'; Json = '{"deviceId":"1","deviceName":"PC-1"}' }
        @{ Name = 'an empty array'; Json = '[]' }
        @{ Name = 'a differently cased field'; Json = '[{"DeviceName":"PC-1"}]' }
        @{ Name = 'date-only and minute-precision strings'; Json = '[{"deviceName":"2025-05-05"},{"deviceName":"2025-05-05T05:05Z"}]' }
    ) {
        $Expected = foreach ($Value in ([CIPP.CippJson]::ConvertFromJson($Json, [string[]]@('deviceName'))).deviceName) { $Value }
        $Actual = [CIPP.CippJson]::ReadStringField($Json, 'deviceName')
        [object]::ReferenceEquals($Actual, $null) | Should -BeFalse
        ConvertTo-Json -InputObject @($Actual) -Compress | Should -BeExactly (ConvertTo-Json -InputObject @($Expected) -Compress)
    }

    It 'returns null for <Name>, so the caller reads it the long way' -ForEach @(
        @{ Name = 'a value read as a date'; Json = '[{"deviceName":"2025-05-05T05:05:05Z"}]' }
        @{ Name = 'a number'; Json = '[{"deviceName":5}]' }
        @{ Name = 'an object value'; Json = '[{"deviceName":{"a":1}}]' }
        @{ Name = 'a non-object record'; Json = '["PC-1"]' }
        @{ Name = 'a repeated field'; Json = '[{"deviceName":"a","DeviceName":"b"}]' }
    ) {
        [object]::ReferenceEquals([CIPP.CippJson]::ReadStringField($Json, 'deviceName'), $null) | Should -BeTrue
    }
}

Describe 'CippJson.ConvertFromJson returned from a function matches ConvertFrom-Json (Invoke-CIPPRestMethod)' {
    It 'returns the same shape for <Json>' -ForEach @(
        @{ Json = '[]' }
        @{ Json = '[{"id":"1"}]' }
        @{ Json = '[{"id":"1"},{"id":"2"}]' }
        @{ Json = '[1,"two",null]' }
        @{ Json = '[[1,2],[3]]' }
        @{ Json = '{"value":[{"id":"1","createdDateTime":"2025-05-05T05:05:05Z"}],"@odata.nextLink":null}' }
        @{ Json = '"text"' }
        @{ Json = 'null' }
        @{ Json = '{"a":{"b":[]}}' }
    ) {
        function Old($Content) { return $Content | ConvertFrom-Json -Depth 100 }
        function New($Content) { return [CIPP.CippJson]::ConvertFromJson($Content) }
        $Expected = Old $Json
        $Actual = New $Json
        @($Actual).Count | Should -Be @($Expected).Count
        ConvertTo-Json -InputObject $Actual -Depth 10 -Compress | Should -BeExactly (ConvertTo-Json -InputObject $Expected -Depth 10 -Compress)
        if ($null -eq $Expected) { $null -eq $Actual | Should -BeTrue } else { $Actual.GetType().Name | Should -Be $Expected.GetType().Name }
    }
}

Describe 'CippJson.ConvertFromJson records behave like records built with Properties.Add' {
    BeforeAll {
        function ConvertTo-SlowRecord([string]$Json) {
            $Parsed = $Json | ConvertFrom-Json -AsHashtable
            $Record = [pscustomobject]@{}
            foreach ($Key in $Parsed.Keys) { $Record.PSObject.Properties.Add([psnoteproperty]::new($Key, $Parsed[$Key])) }
            $Record
        }
    }

    It 'uses the fast member add on this PowerShell' {
        [CIPP.CippJson].Assembly.GetType('CIPP.PSMembers').GetProperty('FastAddAvailable').GetValue($null) | Should -BeTrue
    }

    It 'is found by a member-access site that already cached a miss for that name' {
        $Name = 'zz' + [guid]::NewGuid().ToString('N')
        function Get-Field($Object, $FieldName) { $Object.$FieldName }
        function Get-Static($Object) { $Object.zzStaticProbe }
        $Empty = [pscustomobject]@{ other = 1 }
        foreach ($i in 1..3) { $null = Get-Field $Empty $Name; $null = Get-Static $Empty }

        Get-Field ([CIPP.CippJson]::ConvertFromJson("{`"$Name`":`"v`"}")) $Name | Should -Be 'v'
        Get-Static ([CIPP.CippJson]::ConvertFromJson('{"zzStaticProbe":"s"}')) | Should -Be 's'
    }

    It 'behaves the same for enumeration, Add-Member, Remove, Get-Member and Select-Object' {
        $Json = '{"id":"1","name":"a","nested":{"x":1}}'
        $Fast = [CIPP.CippJson]::ConvertFromJson($Json)
        $Slow = ConvertTo-SlowRecord $Json
        foreach ($Record in $Fast, $Slow) {
            $Record | Add-Member -NotePropertyName extra -NotePropertyValue 2
            $Record.PSObject.Properties.Remove('name')
        }
        $Fast.PSObject.Properties.Name -join ',' | Should -Be ($Slow.PSObject.Properties.Name -join ',')
        (Get-Member -InputObject $Fast -MemberType NoteProperty).Name -join ',' | Should -Be ((Get-Member -InputObject $Slow -MemberType NoteProperty).Name -join ',')
        ($Fast | Select-Object * | ConvertTo-Json -Compress) | Should -Be ($Slow | Select-Object * | ConvertTo-Json -Compress)
        $Fast -is [pscustomobject] | Should -BeTrue
        $Fast.nested.x | Should -Be 1
    }

    It 'rejects a reserved member name as Properties.Add does' {
        { [CIPP.CippJson]::ConvertFromJson('{"psobject":1}') } | Should -Throw '*reserved*'
    }

    It 'keeps the last of two keys that differ only in case, as Properties.Add does' {
        $Record = [pscustomobject]@{}
        $Record.PSObject.Properties.Add([psnoteproperty]::new('a', 1))
        $Record.PSObject.Properties.Add([psnoteproperty]::new('A', 2))
        ([CIPP.CippJson]::ConvertFromJson('{"a":1,"A":2}') | ConvertTo-Json -Compress) | Should -Be ($Record | ConvertTo-Json -Compress)
    }
}

Describe 'CippJson.ConvertFromJsonEach' {
    It 'parses each text like ConvertFromJson, with null for a null, empty or unparseable one' {
        $Rows = [CIPP.CippJson]::ConvertFromJsonEach([string[]]@('{"Id":"1","When":"2025-05-05T05:05:05Z"}', $null, '', '{"Id":', '[1,2]'))
        $Rows | Should -HaveCount 5
        $Rows[0].Id | Should -Be '1'
        Get-Shape $Rows[0].When | Should -Be (Get-Shape ([CIPP.CippJson]::ConvertFromJson('{"When":"2025-05-05T05:05:05Z"}')).When)
        $null -eq $Rows[1] -and $null -eq $Rows[2] -and $null -eq $Rows[3] | Should -BeTrue
        $Rows[4] | Should -Be @(1, 2)
    }
}

Describe 'CippJson.SelectMembers' {
    It 'keeps only the named top-level members, nested values whole, and parses back to the same entries' {
        $Json = '{"a":{"id":"a","tags":["x"],"name":"Zoë } {"},"b":{"id":"b"},"c":{"id":"c"}}'
        $Selected = [CIPP.CippJson]::SelectMembers($Json, [System.Collections.Generic.HashSet[string]]@('c', 'a', 'missing'))
        $Subset = $Selected | ConvertFrom-Json -AsHashtable
        @($Subset.Keys) | Should -Be @('a', 'c')
        $Subset.a.name | Should -Be ($Json | ConvertFrom-Json -AsHashtable).a.name
        $Subset.a.tags | Should -Be @('x')
    }

    It 'matches names ordinally' {
        [CIPP.CippJson]::SelectMembers('{"Abc":1}', [System.Collections.Generic.HashSet[string]]@('abc')) | Should -Be '{}'
    }

    It 'returns null for a JSON value that is not an object, and throws on invalid JSON' {
        [CIPP.CippJson]::SelectMembers('[1]', [System.Collections.Generic.HashSet[string]]@('a')) | Should -BeNullOrEmpty
        { [CIPP.CippJson]::SelectMembers('{"a":', [System.Collections.Generic.HashSet[string]]@('a')) } | Should -Throw
    }
}

Describe 'CippJson.ConvertFromJson field projection' {
    BeforeAll {
        $script:User = '{"id":"u1","displayName":"Jane","@odata.type":"#microsoft.graph.user","manager":{"id":"m1","displayName":"Boss","mail":"b@x"},"assignedLicenses":[{"skuId":"s1","disabledPlans":["p1"]},{"skuId":"s2","disabledPlans":[]}],"members":[{"id":"g1","@odata.type":"#microsoft.graph.group"}]}'
    }

    It 'keeps <Expected> for <Fields>' -ForEach @(
        @{ Fields = @('id', 'displayName'); Expected = '{"id":"u1","displayName":"Jane"}' }
        @{ Fields = @('manager.id'); Expected = '{"manager":{"id":"m1"}}' }
        @{ Fields = @('manager.id', 'manager.mail'); Expected = '{"manager":{"id":"m1","mail":"b@x"}}' }
        @{ Fields = @('assignedLicenses.skuId'); Expected = '{"assignedLicenses":[{"skuId":"s1"},{"skuId":"s2"}]}' }
        @{ Fields = @('ASSIGNEDLICENSES.SKUID'); Expected = '{"assignedLicenses":[{"skuId":"s1"},{"skuId":"s2"}]}' }
        @{ Fields = @('manager', 'manager.id'); Expected = '{"manager":{"id":"m1","displayName":"Boss","mail":"b@x"}}' }
        @{ Fields = @('manager.id', 'manager'); Expected = '{"manager":{"id":"m1","displayName":"Boss","mail":"b@x"}}' }
        @{ Fields = @('@odata.type'); Expected = '{"@odata.type":"#microsoft.graph.user"}' }
        @{ Fields = @('members.@odata.type'); Expected = '{"members":[{"@odata.type":"#microsoft.graph.group"}]}' }
        @{ Fields = @('id.value'); Expected = '{"id":"u1"}' }
        @{ Fields = @('missing.value', 'manager.missing'); Expected = '{"manager":{}}' }
    ) {
        [CIPP.CippJson]::ConvertFromJson($script:User, [string[]]$Fields) | ConvertTo-Json -Compress -Depth 10 | Should -Be $Expected
    }

    It 'keeps everything without a field list' {
        [CIPP.CippJson]::ConvertFromJson($script:User, $null) | ConvertTo-Json -Compress -Depth 10 | Should -Be ($script:User | ConvertFrom-Json | ConvertTo-Json -Compress -Depth 10)
    }

    It 'follows a field list that changes between calls, even one edited in place' {
        $Fields = [string[]]@('id')
        [CIPP.CippJson]::ConvertFromJson($script:User, $Fields) | ConvertTo-Json -Compress | Should -Be '{"id":"u1"}'
        $Fields[0] = 'displayName'
        [CIPP.CippJson]::ConvertFromJson($script:User, $Fields) | ConvertTo-Json -Compress | Should -Be '{"displayName":"Jane"}'
        [CIPP.CippJson]::ConvertFromJson($script:User, [string[]]@('manager.id')) | ConvertTo-Json -Compress | Should -Be '{"manager":{"id":"m1"}}'
    }

    It 'reads the same values as dictionaries for <Fields>' -ForEach @(
        @{ Fields = $null }
        @{ Fields = @('id', 'displayName') }
        @{ Fields = @('manager.id', 'assignedLicenses.skuId', 'members.@odata.type') }
        @{ Fields = @('manager', 'manager.id') }
    ) {
        $List = if ($Fields) { [string[]]$Fields } else { $null }
        [CIPP.CippJson]::ToJson([CIPP.CippJson]::ConvertFromJsonToDictionary($script:User, $List), 10) |
            Should -Be ([CIPP.CippJson]::ToJson([CIPP.CippJson]::ConvertFromJson($script:User, $List), 10))
    }

    It 'keeps the last of two keys that differ only in case, with its casing, as dictionaries too' {
        foreach ($Json in '{"id":"u1","ID":"u2"}', '{"m":{"id":"a"},"M":{"id":"b"}}') {
            foreach ($Fields in $null, [string[]]@('id', 'm.id')) {
                [CIPP.CippJson]::ToJson([CIPP.CippJson]::ConvertFromJsonToDictionary($Json, $Fields), 5) |
                    Should -Be ([CIPP.CippJson]::ToJson([CIPP.CippJson]::ConvertFromJson($Json, $Fields), 5))
            }
        }
    }

    It 'gives dictionary records the member access PowerShell code uses' {
        $Row = [CIPP.CippJson]::ConvertFromJsonToDictionary($script:User, [string[]]@('id', 'manager.id', 'assignedLicenses.skuId', 'members.id'))
        $Row.ID | Should -Be 'u1'
        $Row.missing | Should -BeNullOrEmpty
        $Row.manager.id | Should -Be 'm1'
        $Row.assignedLicenses.skuId | Should -Be @('s1', 's2')
        $Row.members.id | Should -Be 'g1'
        $Rows = [CIPP.CippJson]::ConvertFromJsonToDictionary("[$script:User,$script:User]", [string[]]@('id'))
        $Rows.id | Should -Be @('u1', 'u1')
        @($Rows.Where({ $_.id -eq 'u1' })).Count | Should -Be 2
        [CIPP.CippJson]::ConvertFromJsonToDictionary('{"when":"2025-05-05T05:05:05Z"}', $null).when | Should -BeOfType [datetime]
    }

    It 'projects each record of an array root' {
        $Rows = [CIPP.CippJson]::ConvertFromJson("[$script:User,$script:User]", [string[]]@('manager.id'))
        $Rows.Count | Should -Be 2
        $Rows[1] | ConvertTo-Json -Compress | Should -Be '{"manager":{"id":"m1"}}'
    }
}

Describe 'CippJson.ConvertFromJson reads names and values in place' {
    It 'matches <Name> on its unescaped text, case-insensitively, in both modes' -ForEach @(
        @{ Name = 'an escaped name'; Json = '{"dis\u0070layName":"a","x":1}'; Fields = @('DISPLAYNAME'); Expected = '{"displayName":"a"}' }
        @{ Name = 'a non-ASCII name'; Json = '{"Ünïcode":1,"b":2}'; Fields = @('üNÏCODE'); Expected = '{"Ünïcode":1}' }
        @{ Name = 'an escaped non-ASCII name'; Json = '{"\u00dcn":1,"b":2}'; Fields = @('ün'); Expected = '{"Ün":1}' }
        @{ Name = 'a name longer than 128 characters'; Json = "{""$('a' * 200)"":1,""$('b' * 200)"":2}"; Fields = @('A' * 200); Expected = "{""$('a' * 200)"":1}" }
        @{ Name = 'a path through an escaped name'; Json = '{"m\u0061nager":{"\u0069d":"m1","x":2}}'; Fields = @('manager.id'); Expected = '{"manager":{"id":"m1"}}' }
    ) {
        foreach ($Read in 'ConvertFromJson', 'ConvertFromJsonToDictionary') {
            [CIPP.CippJson]::ToJson([CIPP.CippJson]::$Read($Json, [string[]]$Fields), 5) | Should -BeExactly $Expected
        }
    }

    It 'skips unkept values of any shape' {
        $Json = '{"skip":{"a":[1,{"b":"}\"]"}],"c":null},"arr":[[1],[2,[3]]],"keep":"x","s":"\u0022","n":-1.5e3,"t":true}'
        foreach ($Read in 'ConvertFromJson', 'ConvertFromJsonToDictionary') {
            [CIPP.CippJson]::ToJson([CIPP.CippJson]::$Read($Json, [string[]]@('keep')), 5) | Should -BeExactly '{"keep":"x"}'
        }
    }

    It 'throws on <Name>' -ForEach @(
        @{ Name = 'invalid JSON inside a skipped value'; Json = '{"skip":[1,,2],"keep":1}' }
        @{ Name = 'content after the root value'; Json = '{"keep":1} x' }
        @{ Name = 'an unterminated object'; Json = '{"keep":1' }
        @{ Name = 'whitespace only'; Json = '   ' }
        @{ Name = 'a lone surrogate in the text'; Json = "{""keep"":""$([char]0xD800)""}" }
    ) {
        { [CIPP.CippJson]::ConvertFromJson($Json, [string[]]@('keep')) } | Should -Throw
        { [CIPP.CippJson]::ConvertFromJsonToDictionary($Json, $null) } | Should -Throw
    }

    It 'reads numbers, escaped dates and nested arrays as before' {
        $Json = '{"i":9223372036854775807,"big":9223372036854775808,"d":1.0,"e":1e2,"neg":-0,"date":"2025-05-05T05:05:05\u005A","nested":[[1,2],[]],"empty":[]}'
        foreach ($Fields in $null, [string[]]@('i', 'big', 'd', 'e', 'neg', 'date', 'nested', 'empty')) {
            $Row = [CIPP.CippJson]::ConvertFromJson($Json, $Fields)
            @(foreach ($Name in 'i', 'big', 'd', 'e', 'neg', 'date') { Get-Shape $Row.$Name }) -join '; ' |
                Should -BeExactly 'Int64 9223372036854775807; Double 9.22337203685478E+18; Double 1; Double 100; Int64 0; DateTime Utc 2025-05-05T05:05:05.0000000Z'
            $Row.nested.GetType().Name | Should -Be 'Object[]'
            $Row.nested[0].GetType().Name | Should -Be 'Object[]'
            $Row.empty.GetType().Name | Should -Be 'Object[]'
            [CIPP.CippJson]::ToJson($Row, 5) | Should -BeExactly '{"i":9223372036854775807,"big":9.223372036854776E+18,"d":1.0,"e":100.0,"neg":0,"date":"2025-05-05T05:05:05Z","nested":[[1,2],[]],"empty":[]}'
        }
    }

    It 'reads ReadStringField through an escaped or differently cased name' {
        [CIPP.CippJson]::ReadStringField('[{"dev\u0069ceName":"a"},{"DEVICENAME":"b","x":[1]}]', 'deviceName') | Should -Be @('a', 'b')
    }
}
