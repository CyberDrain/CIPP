BeforeAll {
    $script:RepoRoot = Split-Path -Parent (Split-Path -Parent (Split-Path -Parent $PSCommandPath))
    Add-Type -Path (Join-Path $RepoRoot 'Shared/CIPPSharp/bin/CIPPSharp.dll')

    function Write-LogMessage { param($API, $tenant, $message, $Sev, $LogData) }
    function Set-CippBaselineRunContext { param($RunId) }
    function Get-CippTable { param($tablename) @{ TableName = $tablename } }
    function Get-CIPPAzDataTableEntity { param($TableName, $Filter) }
    function Remove-CIPPAzDataTableEntity { param($Entity, [switch]$Force) }
    function Add-CIPPBaselineHistoryEvent { param($TenantFilter, $Standard, $Mode, $TriggeredBy, $Outcome, $Detail, $RunId, $Remediated) }
    function Set-CIPPBaselineResult { param($Result, $Prior, $RunId, $Detail) }
    function Send-CIPPBaselineAlert { param($Result) }
    function Get-CIPPTextReplacement { param($TenantFilter, $Text, [switch]$EscapeForJson) $Text }
    function Get-CIPPTenantCapabilities { param($TenantFilter) }
    function Get-CIPPBaselineDefinition { param($Name) }
    function Wait-CIPPBaselineCacheReady { param($TenantFilter, $Definition, $RunId) $false }
    function Set-CIPPDBCacheDefenderIndicators { param($TenantFilter) }
    function Get-CIPPDbItem { param($TenantFilter, $Type, [switch]$CountsOnly) }
    function Get-CippException { param($Exception) [pscustomobject]@{ NormalizedError = $Exception.Exception.Message } }
    function New-GraphPOSTRequest { param($uri, $tenantid, $body, $type, $scope, $AsApp) }

    . (Join-Path $RepoRoot 'Modules/CIPPCore/Public/ConvertTo-CIPPODataFilterValue.ps1')
    . (Join-Path $RepoRoot 'Modules/CIPPCore/Public/Get-CIPPIntuneCompareExclusions.ps1')
    . (Join-Path $RepoRoot 'Modules/CIPPCore/Public/Compare-CIPPIntuneObject.ps1')
    . (Join-Path $RepoRoot 'Modules/CIPPCore/Public/Import-CIPPDefenderIndicator.ps1')
    . (Join-Path $RepoRoot 'Modules/CIPPBaselines/Public/Helpers/Get-CIPPBaselineCommand.ps1')
    . (Join-Path $RepoRoot 'Modules/CIPPBaselines/Public/Helpers/Expand-CIPPBaselineToken.ps1')
    . (Join-Path $RepoRoot 'Modules/CIPPBaselines/Public/Helpers/Invoke-CIPPBaselineStandard.ps1')
    $script:HookPath = Join-Path $RepoRoot 'Modules/CIPPBaselines/Public/PrepareHooks/Get-CIPPBaselineDefenderIndicatorTemplateState.ps1'
    $script:ExecutorPath = Join-Path $RepoRoot 'Modules/CIPPBaselines/Public/Executors/Invoke-CIPPBaselineDefenderIndicatorTemplate.ps1'
    . $script:HookPath
    . $script:ExecutorPath
    $script:Definition = Get-Content (Join-Path $RepoRoot 'Config/BaselineStandards/Templates/DefenderIndicatorTemplate.json') -Raw | ConvertFrom-Json

    $script:Tenant = 'contoso.onmicrosoft.com'
    $script:TemplateId = 'abcd1234-1111-2222-3333-444455556666'
    $script:OtherId = 'ffff0000-1111-2222-3333-444455556666'

    function Set-Template([string[]]$Values, [string]$Action = 'Block', [string]$Type = 'DomainName', [hashtable]$Extra = @{}) {
        $script:Template = @{ templateName = 'Bad sites'; indicatorType = $Type; action = $Action; values = @($Values); title = 'Bad site'; description = ''; severity = $null } + @{}
        foreach ($Key in $Extra.Keys) { $script:Template[$Key] = $Extra[$Key] }
    }
    function New-Entry($Id, $Value, $Action = 'Block', $Description = 'by hand', $Type = 'DomainName', $Groups = @(), $GroupIds = @()) {
        @{ id = "$Id"; indicatorValue = $Value; indicatorType = $Type; action = $Action; description = $Description; rbacGroupNames = @($Groups); rbacGroupIds = @($GroupIds) }
    }
    function Get-Mark($Action, $Id = $script:TemplateId) { "CIPP template $($Id.Substring(0, 8)) $Action" }
    function Set-Cache($Entries, $Count) {
        $Rows = [System.Collections.Generic.List[object]]::new()
        foreach ($Entry in @($Entries)) { $Rows.Add([pscustomobject]@{ RowKey = "DefenderIndicators-$($Entry.id)"; Data = ($Entry | ConvertTo-Json -Depth 5 -Compress) }) }
        if ($null -ne $Count) { $Rows.Add([pscustomobject]@{ RowKey = 'DefenderIndicators-Count'; DataCount = $Count }) }
        $script:CacheRows = $Rows
    }
    function Get-State { Get-CIPPBaselineDefenderIndicatorTemplateState -Item ([pscustomobject]@{ Variables = [pscustomobject]@{ defenderIndicatorTemplate = $script:TemplateId } }) -TenantFilter $script:Tenant }
    function Invoke-Fix($State) { Invoke-CIPPBaselineDefenderIndicatorTemplate -Remediate $null -TenantFilter $script:Tenant -Current $State.Current }
    function Get-Imported { @(foreach ($Post in $script:Posts) { if ($Post.Uri -like '*/import') { ($Post.Body | ConvertFrom-Json).Indicators } }) }
    function Get-Deleted { @(foreach ($Post in $script:Posts) { if ($Post.Uri -like '*/BatchDelete') { ($Post.Body | ConvertFrom-Json).IndicatorIds } }) }
    function Invoke-Engine($Mode = 'run') {
        Invoke-CIPPBaselineStandard -Mode $Mode -Item @{
            TenantFilter = $script:Tenant; Standard = 'DefenderIndicatorTemplate#1'; BaseName = 'DefenderIndicatorTemplate'
            Variables = [PSCustomObject]@{ defenderIndicatorTemplate = $script:TemplateId }; Tiers = @(); AlertEnabled = $false; RemediateEnabled = $true
        }
    }
}

Describe 'DefenderIndicatorTemplate baseline' {
    BeforeEach {
        $script:Posts = [System.Collections.Generic.List[object]]::new()
        $script:Refuse = @{}
        $script:Logs = [System.Collections.Generic.List[object]]::new()
        Set-Template -Values @('bad.example', 'worse.example')
        Set-Cache -Entries @() -Count 0
        Mock Write-LogMessage { $script:Logs.Add([pscustomobject]@{ Message = $message; Sev = $Sev; LogData = $LogData }) }
        Mock Get-CIPPAzDataTableEntity {
            if ($Filter -like "*'DefenderIndicatorTemplate'*$($script:TemplateId)*") { [pscustomobject]@{ RowKey = $script:TemplateId; JSON = ($script:Template | ConvertTo-Json -Depth 5 -Compress) } }
        }
        Mock Get-CIPPDbItem { $script:CacheRows }
        Mock Get-CIPPBaselineDefinition { $script:Definition }
        Mock Get-CIPPTenantCapabilities { [pscustomobject]@{ MDE_LITE = $true } }
        Mock Set-CIPPBaselineResult {}
        Mock Set-CIPPDBCacheDefenderIndicators {}
        Mock New-GraphPOSTRequest {
            $script:Posts.Add([pscustomobject]@{ Uri = $uri; Tenant = $tenantid; Body = $body })
            if ($uri -like '*/import') {
                [pscustomobject]@{ value = @(foreach ($Item in ($body | ConvertFrom-Json).Indicators) {
                            $Reason = $script:Refuse[$Item.indicatorValue]
                            [pscustomobject]@{ id = if ($Reason) { $null } else { "new-$($Item.indicatorValue)" }; indicator = $Item.indicatorValue; isFailed = [bool]$Reason; failureReason = $Reason }
                        }) }
            }
        }
    }

    It 'imports the missing values with the template mark, note, severity and Audit alert' {
        Set-Template -Values @('bad.example') -Action 'Audit' -Extra @{ description = 'Ticket 4411'; severity = 'High' }
        $State = Get-State
        $State.Current.missing | Should -Be @('bad.example')
        Invoke-Fix $State
        $Sent = (Get-Imported)[0]
        $Sent.description | Should -BeExactly 'CIPP template abcd1234 Audit: Ticket 4411'
        $Sent.indicatorType | Should -BeExactly 'DomainName'
        $Sent.action | Should -BeExactly 'Audit'
        $Sent.title | Should -BeExactly 'Bad site'
        $Sent.severity | Should -BeExactly 'High'
        $Sent.generateAlert | Should -BeTrue
        $Sent.PSObject.Properties.Name | Should -Not -Contain 'expirationTime'
        $script:Posts[0].Tenant | Should -BeExactly $script:Tenant
    }

    It 'never deletes or doubles a hand-made entry with another action, and names it' {
        Set-Cache -Entries @(New-Entry 1 'bad.example' 'Allowed') -Count 1
        $State = Get-State
        $State.Current.conflicts | Should -Be @('bad.example (Allowed)')
        $State.Current.missing | Should -Be @('worse.example')
        Invoke-Fix $State
        @((Get-Imported).indicatorValue) | Should -Be @('worse.example')
        @(Get-Deleted) | Should -HaveCount 0
    }

    It 'counts a hand-made entry with the same action as present and never removes it' {
        Set-Cache -Entries @(New-Entry 1 'bad.example' 'Block'), (New-Entry 2 'worse.example' 'Block') -Count 2
        $State = Get-State
        @($State.Current.missing) | Should -HaveCount 0
        @($State.Current.conflicts) | Should -HaveCount 0
        @($State.Current.retired) | Should -HaveCount 0
    }

    It 'treats our entry whose action someone changed in Defender as theirs' {
        Set-Cache -Entries @(New-Entry 1 'bad.example' 'Allowed' (Get-Mark 'Block')), (New-Entry 2 'gone.example' 'Warn' (Get-Mark 'Block')) -Count 2
        $State = Get-State
        $State.Current.conflicts | Should -Be @('bad.example (Allowed)')
        @($State.Current.retired) | Should -HaveCount 0
        Invoke-Fix $State
        @(Get-Deleted) | Should -HaveCount 0
        @((Get-Imported).indicatorValue) | Should -Be @('worse.example')
    }

    It 'does not read a BlockAndRemediate mark as a Block mark' {
        Set-Template -Values @() -Type 'FileSha256'
        Set-Cache -Entries @(New-Entry 1 ('a' * 64) 'Block' (Get-Mark 'BlockAndRemediate') 'FileSha256') -Count 1
        @((Get-State).Current.retired) | Should -HaveCount 0
    }

    It 'imports Block before it deletes our Audit entry' {
        Set-Template -Values @('bad.example')
        Set-Cache -Entries @(New-Entry 7 'bad.example' 'Audit' (Get-Mark 'Audit')) -Count 1
        $State = Get-State
        $State.Current.missing | Should -Be @('bad.example')
        $State.Current.retired | Should -Be @('bad.example (Audit)')
        @($State.Current.conflicts) | Should -HaveCount 0
        Invoke-Fix $State
        @($script:Posts.Uri) | Should -Be @('https://api.securitycenter.microsoft.com/api/indicators/import', 'https://api.securitycenter.microsoft.com/api/indicators/BatchDelete')
        @(Get-Deleted) | Should -Be @('7')
    }

    It 'keeps our Audit entry when Defender refuses the Block, and deletes what moved for the values it accepted' {
        Set-Cache -Entries @(New-Entry 7 'bad.example' 'Audit' (Get-Mark 'Audit')), (New-Entry 8 'worse.example' 'Audit' (Get-Mark 'Audit')) -Count 2
        $script:Refuse = @{ 'bad.example' = 'Invalid domain' }
        Invoke-Fix (Get-State)
        @(Get-Deleted) | Should -Be @('8')
        $Warning = $script:Logs.Where({ $_.Sev -eq 'Warning' })[0]
        $Warning.Message | Should -BeLike '*1 values were not added: bad.example (Invalid domain)'
        $Warning.LogData.Refused[0].reason | Should -Be 'Invalid domain'
    }

    It 'keeps our Audit entry and throws when the import call itself fails' {
        Set-Template -Values @('bad.example')
        Set-Cache -Entries @(New-Entry 7 'bad.example' 'Audit' (Get-Mark 'Audit')) -Count 1
        Mock New-GraphPOSTRequest { throw 'Forbidden' } -ParameterFilter { $uri -like '*/import' }
        { Invoke-Fix (Get-State) } | Should -Throw "Nothing was changed for Defender indicator template 'Bad sites': bad.example was not added: Forbidden."
        @(Get-Deleted) | Should -HaveCount 0
    }

    It 'keeps our old entry while the new action conflicts with one made by hand' {
        Set-Template -Values @('bad.example')
        Set-Cache -Entries @(New-Entry 7 'bad.example' 'Audit' (Get-Mark 'Audit')), (New-Entry 9 'bad.example' 'Allowed') -Count 2
        { Invoke-Fix (Get-State) } | Should -Throw '*bad.example (Allowed) is already there. CIPP never changes an entry it did not create.'
        @($script:Posts) | Should -HaveCount 0
    }

    It 'removes our old entry at once when the new action is already there' {
        Set-Template -Values @('bad.example')
        Set-Cache -Entries @(New-Entry 7 'bad.example' 'Audit' (Get-Mark 'Audit')), (New-Entry 9 'bad.example' 'Block') -Count 2
        Invoke-Fix (Get-State)
        @(Get-Imported) | Should -HaveCount 0
        @(Get-Deleted) | Should -Be @('7')
    }

    It 'removes only our entry for a value taken off the template' {
        Set-Template -Values @('kept.example')
        Set-Cache -Entries @(
            (New-Entry 1 'gone.example' 'Block' (Get-Mark 'Block'))
            (New-Entry 2 'gone.example' 'Allowed' 'by hand')
            (New-Entry 3 'gone.example' 'Warn' (Get-Mark 'Warn' $script:OtherId))
            (New-Entry 4 'kept.example' 'Block' (Get-Mark 'Block'))
            (New-Entry 5 'other.example' 'Block' (Get-Mark 'Block' $script:OtherId))
        ) -Count 5
        $State = Get-State
        $State.Current.retired | Should -Be @('gone.example (Block)')
        Invoke-Fix $State
        @(Get-Deleted) | Should -Be @('1')
        @(Get-Imported) | Should -HaveCount 0
    }

    It 'reports a <Case> entry limited to device groups as a conflict and never touches it' -ForEach @(
        @{ Case = 'hand-made same action'; Action = 'Block'; Description = 'by hand'; Names = @('Servers'); Ids = @(); Text = 'bad.example (Block, for specific device groups)' }
        @{ Case = 'our own'; Action = 'Block'; Description = 'CIPP template abcd1234 Block'; Names = @(); Ids = @(12); Text = 'bad.example (Block, for specific device groups)' }
    ) {
        Set-Template -Values @('bad.example')
        Set-Cache -Entries @(New-Entry 1 'bad.example' $Action $Description 'DomainName' $Names $Ids) -Count 1
        $State = Get-State
        $State.Current.conflicts | Should -Be @($Text)
        @($State.Current.missing) | Should -HaveCount 0
        { Invoke-Fix $State } | Should -Throw '*already there*'
        @($script:Posts) | Should -HaveCount 0
    }

    It 'says when the conflicting entry comes from another CIPP template' {
        Set-Template -Values @('bad.example')
        Set-Cache -Entries @(New-Entry 1 'bad.example' 'Allowed' (Get-Mark 'Allowed' $script:OtherId)) -Count 1
        (Get-State).Current.conflicts | Should -Be @('bad.example (Allowed, from another CIPP template)')
    }

    It 'ignores the same value under another indicator type' {
        Set-Template -Values @('bad.example')
        Set-Cache -Entries @(New-Entry 1 'bad.example' 'Allowed' 'by hand' 'Url') -Count 1
        $State = Get-State
        @($State.Current.conflicts) | Should -HaveCount 0
        $State.Current.missing | Should -Be @('bad.example')
    }

    It 'does not count an entry that expired since the last collection, and keeps the old entry until the new one is accepted' {
        $Expired = New-Entry 1 'bad.example' 'Block'
        $Expired.expirationTime = [datetime]::UtcNow.AddMinutes(-5).ToString('o')
        $Running = New-Entry 2 'worse.example' 'Block'
        $Running.expirationTime = [datetime]::UtcNow.AddDays(5).ToString('o')
        Set-Template -Values @('bad.example', 'worse.example')
        Set-Cache -Entries @($Expired, $Running, (New-Entry 3 'bad.example' 'Audit' (Get-Mark 'Audit'))) -Count 3
        $State = Get-State
        $State.Current.missing | Should -Be @('bad.example')
        @($State.Current.retiredEntries)[0].awaitsNewEntry | Should -BeTrue
    }

    It 'does not withdraw indicators when an imported template omits the values field' {
        $script:Template.Remove('values')
        Set-Cache -Entries @(New-Entry 1 'bad.example' 'Block' (Get-Mark 'Block')) -Count 1
        (Invoke-Engine).Status | Should -Be 'Error'
        @($script:Posts) | Should -HaveCount 0
    }

    It 'matches imported values in mixed case to manual and template entries without writing either' {
        Set-Template -Values @('Bad.example', 'WORSE.example')
        Set-Cache -Entries @(
            (New-Entry 1 'bad.example' 'Block')
            (New-Entry 2 'worse.example' 'Block' (Get-Mark 'Block'))
        ) -Count 2
        (Invoke-Engine).Status | Should -Be 'Compliant'
        @($script:Posts) | Should -HaveCount 0
    }

    It 'grades and removes only retired entries for an emptied template' {
        Set-Template -Values @()
        Set-Cache -Entries @(New-Entry 1 'bad.example' 'Block' (Get-Mark 'Block')), (New-Entry 2 'hand.example' 'Block') -Count 2
        $State = Get-State
        @($State.Current.missing) | Should -HaveCount 0
        @($State.Current.conflicts) | Should -HaveCount 0
        $State.Current.retired | Should -Be @('bad.example (Block)')
        Invoke-Fix $State
        @(Get-Deleted) | Should -Be @('1')
        @(Get-Imported) | Should -HaveCount 0
    }

    It 'grades an emptied template with nothing left as compliant' {
        Set-Template -Values @()
        $Result = Invoke-Engine 'compare'
        $Result.Status | Should -Be 'Compliant'
    }

    It 'drifts, repairs and leaves the run to verify' {
        $Result = Invoke-Engine
        $Result.Outcome | Should -Be 'Remediated'
        $Result.PendingVerification | Should -BeTrue
        $Result.CacheType | Should -Be @('DefenderIndicators')
        @((Get-Imported).indicatorValue) | Should -Be @('bad.example', 'worse.example')
    }

    It 'records an Error, not Compliant, when a conflict is all that is open' {
        Set-Template -Values @('bad.example')
        Set-Cache -Entries @(New-Entry 1 'bad.example' 'Allowed') -Count 1
        $Result = Invoke-Engine
        $Result.Status | Should -Be 'Error'
        $Result.Remediated | Should -BeFalse
        $Result.CurrentValue.conflicts | Should -Be @('bad.example (Allowed)')
    }

    It 'reports No Data and writes nothing for a <Case> cache' -ForEach @(
        @{ Case = 'partial'; Entries = 1; Count = 2 }
        @{ Case = 'never collected'; Entries = 0; Count = $null }
        @{ Case = 'uncounted'; Entries = 1; Count = $null }
    ) {
        Set-Cache -Entries @(if ($Entries) { New-Entry 1 'bad.example' 'Block' (Get-Mark 'Block') }) -Count $Count
        (Get-State).Current | Should -BeNullOrEmpty
        (Invoke-Engine 'compare').Status | Should -Be 'No Data'
        $null = Invoke-Engine 'run'
        @($script:Posts) | Should -HaveCount 0
        Should -Invoke Set-CIPPBaselineResult -Times 0 -Exactly -ParameterFilter { $Result.Status -eq 'Compliant' }
    }

    It 'grades an empty collected cache as all missing' {
        $State = Get-State
        $State.Current.missing | Should -Be @('bad.example', 'worse.example')
        @($State.Current.retired) | Should -HaveCount 0
    }

    It 'is a settings error when the template is gone, and writes nothing' {
        Mock Get-CIPPAzDataTableEntity {}
        $State = Get-State
        $State.ConfigError | Should -BeTrue
        $State.NoDataReason | Should -BeLike '*no longer exists*'
    }

    It 'sends a percent-encoded URL without CIPP variable expansion' {
        Set-Template -Values @('https://bad.example/%25tenantid%25') -Type 'Url'
        Invoke-Fix (Get-State)
        $script:Posts[0].Body | Should -Not -BeLike '*%*'
        (Get-Imported)[0].indicatorValue | Should -BeExactly 'https://bad.example/%25tenantid%25'
    }

    It 'imports and deletes 1,200 values in batches of 500' {
        $Values = @(for ($i = 0; $i -lt 1200; $i++) { "new$i.example" })
        Set-Template -Values $Values
        Set-Cache -Entries @(for ($i = 0; $i -lt 1200; $i++) { New-Entry "old$i" "old$i.example" 'Block' (Get-Mark 'Block') }) -Count 1200
        Invoke-Fix (Get-State)
        $Import = @($script:Posts.Where({ $_.Uri -like '*/import' }))
        $Delete = @($script:Posts.Where({ $_.Uri -like '*/BatchDelete' }))
        @(foreach ($Post in $Import) { @(($Post.Body | ConvertFrom-Json).Indicators).Count }) | Should -Be @(500, 500, 200)
        @(foreach ($Post in $Delete) { @(($Post.Body | ConvertFrom-Json).IndicatorIds).Count }) | Should -Be @(500, 500, 200)
        @(Get-Deleted | Sort-Object -Unique) | Should -HaveCount 1200
    }

    It 'throws a readable message with the first ten values when every value is refused' {
        $Values = @(for ($i = 0; $i -lt 12; $i++) { 'v{0:d2}.example' -f $i })
        Set-Template -Values $Values
        foreach ($Value in $Values) { $script:Refuse[$Value] = 'Nope' }
        { Invoke-Fix (Get-State) } | Should -Throw '*v09.example was not added: Nope (and 2 more).'
    }

    It 'fails when a retired entry cannot be removed and nothing else changed' {
        Set-Template -Values @()
        Set-Cache -Entries @(New-Entry 1 'bad.example' 'Block' (Get-Mark 'Block')) -Count 1
        Mock New-GraphPOSTRequest { throw 'Too many requests' }
        { Invoke-Fix (Get-State) } | Should -Throw '*could not remove retired indicators: Too many requests*'
    }

    It 'never writes from a missing read' {
        { Invoke-CIPPBaselineDefenderIndicatorTemplate -Remediate $null -TenantFilter $script:Tenant -Current $null } | Should -Throw 'Nothing was written*'
        @($script:Posts) | Should -HaveCount 0
    }
}

Describe 'DefenderIndicatorTemplate reads only the cache' {
    It 'calls no Graph, Exchange or Defender read in the hook or the executor' {
        $Reads = @(foreach ($Path in $script:HookPath, $script:ExecutorPath) {
                $Ast = [System.Management.Automation.Language.Parser]::ParseFile($Path, [ref]$null, [ref]$null)
                foreach ($Command in $Ast.FindAll({ param($n) $n -is [System.Management.Automation.Language.CommandAst] }, $true)) {
                    $Name = $Command.GetCommandName()
                    if ($Name -match '^(New-GraphGetRequest|New-GraphBulkRequest|New-ExoRequest|New-ExoBulkRequest|Get-CIPPDefenderIndicator|Add-CIPPDefenderIndicator|Get-GraphRequestList|Invoke-RestMethod|Invoke-WebRequest|Invoke-CIPPRestMethod)$') { $Name }
                }
                $Source = Get-Content -LiteralPath $Path -Raw
                foreach ($Match in [regex]::Matches($Source, 'api\.securitycenter\.microsoft\.com/api/indicators(?![/])|\[CIPP\.CIPPRestClient\]')) { $Match.Value }
            })
        $Reads | Should -BeNullOrEmpty
    }
}
