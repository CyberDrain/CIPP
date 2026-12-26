# The Defender web content filtering baseline, run through the real engine, collector, hook, executor and write
# helpers against a stand-in portal that behaves as a live probe showed.

BeforeAll {
    . (Join-Path (Split-Path -Parent (Split-Path -Parent $PSCommandPath)) 'Fixtures/DefenderWebFiltering/Portal.ps1')

    function Set-CippBaselineRunContext { param($RunId) }
    function Get-CippTable { param($tablename) @{ TableName = $tablename } }
    function Get-CIPPAzDataTableEntity { param($TableName, $Filter) }
    function Add-CIPPAzDataTableEntity { param($TableName, $Entity, [switch]$Force) }
    function Remove-CIPPAzDataTableEntity { param($TableName, $Entity, [switch]$Force) }
    function Add-CIPPBaselineHistoryEvent { param($TenantFilter, $Standard, $Mode, $TriggeredBy, $Outcome, $Detail, $RunId, $Remediated) }
    function Set-CIPPBaselineResult { param($Result, $Prior, $RunId, $Detail) }
    function Send-CIPPBaselineAlert { param($Result) }
    function Get-CIPPTenantCapabilities { param($TenantFilter) }
    function Get-CIPPBaselineDefinition { param($Name) }

    $Core = Join-Path $script:RepoRoot 'Modules/CIPPCore/Public'
    foreach ($Name in 'ConvertTo-CIPPODataFilterValue', 'Get-CIPPIntuneCompareExclusions', 'Compare-CIPPIntuneObject') { . (Join-Path $Core "$Name.ps1") }
    $Baselines = Join-Path $script:RepoRoot 'Modules/CIPPBaselines/Public'
    foreach ($Name in 'Get-CIPPBaselineCommand', 'Expand-CIPPBaselineToken', 'Wait-CIPPBaselineCacheReady', 'Invoke-CIPPBaselineStandard') { . (Join-Path $Baselines "Helpers/$Name.ps1") }
    $script:HookPath = Join-Path $Baselines 'PrepareHooks/Get-CIPPBaselineDefenderWebContentFilteringState.ps1'
    $script:ExecutorPath = Join-Path $Baselines 'Executors/Invoke-CIPPBaselineDefenderWebContentFiltering.ps1'
    . $script:HookPath
    . $script:ExecutorPath
    . (Join-Path $script:RepoRoot 'Modules/CIPPDB/Public/DBCache/Set-CIPPDBCacheDefenderWebFiltering.ps1')
    $script:Definition = Get-Content (Join-Path $script:RepoRoot 'Config/BaselineStandards/Defender Standards/DefenderWebContentFiltering.json') -Raw | ConvertFrom-Json

    $script:Tenant = 'contoso.onmicrosoft.com'
    $script:Cipp = 'CIPP Web Content Filtering'
    $script:All28 = @(7, 12, 14, 18, 19, 21, 23, 26, 29, 33, 39, 46, 47, 48, 51, 52, 62, 65, 67, 68, 70, 73, 75, 76, 77, 78, 84, 92)

    function New-Item-Work([string[]]$Categories = @('Cults'), [bool]$Remediate = $true) {
        # The picker saves {label, value} objects
        $Picked = @($Categories | ForEach-Object { [pscustomobject]@{ label = "group: $_"; value = $_ } })
        @{
            TenantFilter = $script:Tenant; Standard = 'DefenderWebContentFiltering'; BaseName = 'DefenderWebContentFiltering'
            Variables = [PSCustomObject]@{ blockedCategories = $Picked }; Tiers = @(); AlertEnabled = $false; RemediateEnabled = $Remediate
        }
    }
    function Invoke-Engine([string[]]$Categories = @('Cults'), [switch]$Force, [bool]$Remediate = $true) {
        Invoke-CIPPBaselineStandard -Mode 'run' -Item (New-Item-Work -Categories $Categories -Remediate $Remediate) -Force:$Force
    }
    # What the run's post-execution does after a write
    function Invoke-Refresh { Set-CIPPDBCacheDefenderWebFiltering -TenantFilter $script:Tenant }
    function Get-Write { @($script:Portal.Requests.Where({ $_.Method -ne 'GET' })) }
    function Get-Read { @($script:Portal.Requests.Where({ $_.Method -eq 'GET' -and $_.Path -like '*webcategory*' })) }
    function Get-Own { $script:Portal.Policies.Where({ $_.PolicyName -ceq $script:Cipp }, 'First')[0] }
}

Describe 'DefenderWebContentFiltering baseline' {
    BeforeEach {
        Reset-FakePortal
        $script:Prior = $null
        Mock Invoke-CIPPRestMethod { Invoke-FakePortal -Uri $Uri -Method $Method -Body $Body }
        Mock Test-Connection { $true }
        Mock Start-Sleep { Invoke-FakeSleep $Seconds }
        Mock Write-LogMessage {}
        Mock New-CIPPDbRequest { Get-FakeRow $TenantFilter }
        Mock Add-CIPPDbItem { Set-FakeRow $TenantFilter $InputObject[0] }
        Mock Get-CIPPDbItem {
            if ($script:Rows.ContainsKey($TenantFilter)) { [pscustomobject]@{ RowKey = 'DefenderWebFiltering-Count'; DataCount = 1; Timestamp = $script:Rows[$TenantFilter].Timestamp } }
        }
        Mock Get-CIPPBaselineDefinition { $script:Definition }
        Mock Get-CIPPTenantCapabilities { [pscustomobject]@{ MDE_SMB = $true } }
        Mock Get-CIPPAzDataTableEntity { $script:Prior }
        Mock Set-CIPPBaselineResult {
            $script:Prior = [pscustomobject]@{ RowKey = 'DefenderWebContentFiltering'; StandardName = 'DefenderWebContentFiltering'; Status = $Result.Status; PendingVerification = $Result.PendingVerification; LastRemediated = $(if ($Result.Remediated) { [datetimeoffset]::UtcNow.ToUnixTimeSeconds() }); LastRun = [datetimeoffset]::UtcNow.ToUnixTimeSeconds() }
        }
    }

    Context 'CIPP policy and its writes' {
        It 'creates its policy with every category, the chosen blocked and the rest audited, for all devices' {
            $Result = Invoke-Engine

            $Result.Outcome | Should -Be 'Remediated'
            $Writes = Get-Write
            $Writes.Method | Should -Be 'POST'
            $Writes[0].Host | Should -Be 'mde-rsp-apiportal-prd-eus3.securitycenter.windows.com'
            $Writes[0].Path | Should -Be '/api/cloud/portal/webcategory/policy'
            # The create the probe proved, under CIPP's name
            $Writes[0].Body | Should -BeExactly $script:Wire.post_all28.Replace('"PolicyName":"CIPPDef all28"', '"PolicyName":"CIPP Web Content Filtering"')
        }

        It 'moves categories in place with one PUT, the body the probe proved' {
            Add-FakePolicy list_all28 @{ PolicyName = $script:Cipp }

            $Result = Invoke-Engine -Categories 'Cults', 'Tasteless', 'Child abuse images', 'Self-harm'

            $Result.Outcome | Should -Be 'Remediated'
            $Writes = Get-Write
            $Writes.Method | Should -Be 'PUT'
            $Writes[0].Body | Should -BeExactly $script:Wire.put_move.Replace('"PolicyName":"CIPPDef all28"', '"PolicyName":"CIPP Web Content Filtering"')
            (Get-Own).BlockedCategoryIds | Should -Be @(62, 77, 78, 84)
        }

        It 'never sends a PUT when a category is missing: it removes the policy and creates it again' {
            Add-FakePolicy list_two @{ PolicyName = $script:Cipp }
            $script:Portal.Policies.RemoveAt(1)

            $Result = Invoke-Engine

            $Result.Outcome | Should -Be 'Remediated'
            (Get-Write).Method | Should -Be @('DELETE', 'POST')
            $Sent = (Get-Write)[0].Body | ConvertFrom-Json -NoEnumerate
            , $Sent | Should -BeOfType [object[]]
            $Sent | Should -HaveCount 1
            $Sent[0].IndicatorValueIdMappings.'7' | Should -Be 121
            @(@((Get-Own).BlockedCategoryIds; (Get-Own).AuditCategoryIds) | Sort-Object) | Should -Be $script:All28
        }

        It 'removes and creates again a policy that <Case>' -ForEach @(
            @{ Case = 'only covers some device groups'; Wire = 'list_all28'; Set = @{ RbacGroupIds = @(1) }; Reason = 'Only covers some device groups' }
            @{ Case = 'lists a category as blocked and audited'; Wire = 'list_both'; Set = @{}; Reason = 'Lists a category as both blocked and audited' }
        ) {
            $Policy = @{ PolicyName = $script:Cipp }
            foreach ($Key in $Set.Keys) { $Policy[$Key] = $Set[$Key] }
            Add-FakePolicy $Wire $Policy

            $Result = Invoke-Engine

            $Result.Outcome | Should -Be 'Remediated'
            (Get-Write).Method | Should -Be @('DELETE', 'POST')
            (Get-Own).RbacGroupIds | Should -HaveCount 0
            $script:Prior = $null
            Reset-FakePortal
            Add-FakePolicy $Wire $Policy
            (Invoke-Engine -Remediate $false).CurrentValue.cippPolicy | Should -Be $Reason
        }

        It 'keeps a category it does not know in its list, in place and when creating again' {
            Add-FakePolicy list_all28 @{ PolicyName = $script:Cipp }
            (Get-Own).AuditCategoryIds = @((Get-Own).AuditCategoryIds; 99999)
            (Get-Own).IndicatorValueIdMappings | Add-Member -NotePropertyName '99999' -NotePropertyValue 53

            $null = Invoke-Engine -Categories 'Gambling'

            (Get-Write).Method | Should -Be 'PUT'
            ((Get-Write)[0].Body | ConvertFrom-Json).AuditCategoryIds | Should -Contain 99999

            Reset-FakePortal
            $script:Prior = $null
            Add-FakePolicy list_unknown @{ PolicyName = $script:Cipp }
            $null = Invoke-Engine
            (Get-Write).Method | Should -Be @('DELETE', 'POST')
            ((Get-Write)[1].Body | ConvertFrom-Json).AuditCategoryIds | Should -Contain 99999
        }

        It 'takes Forbidden on the delete as already gone and still creates the policy' {
            Add-FakePolicy list_two @{ PolicyName = $script:Cipp }
            $script:Portal.Policies.RemoveAt(1)
            Set-CIPPDBCacheDefenderWebFiltering -TenantFilter $script:Tenant
            $script:Portal.Policies.Clear()

            $Result = Invoke-Engine

            $Result.Outcome | Should -Be 'Remediated'
            (Get-Write).Method | Should -Be @('DELETE', 'POST')
            Get-Own | Should -Not -BeNullOrEmpty
        }

        It 'says the policy was removed, and what Defender answered, when the new one is refused' {
            Add-FakePolicy list_two @{ PolicyName = $script:Cipp }
            $script:Portal.Policies.RemoveAt(1)
            $script:Portal.Refuse['POST'] = @{ Status = 400; Content = $script:Wire.post_exists }

            $Result = Invoke-Engine

            $Result.Status | Should -Be 'Error'
            Should -Invoke Set-CIPPBaselineResult -Times 1 -Exactly -ParameterFilter { $Detail -like "*'CIPP Web Content Filtering' was removed*refused the new one: BadRequest*" }
        }

        It 'is Compliant in the check after the run although Defender lists <Case> only after two seconds' -ForEach @(
            @{ Case = 'a new policy'; Fixture = $null }
            @{ Case = 'a change'; Fixture = 'list_all28' }
            @{ Case = 'a policy made again'; Fixture = 'list_two' }
        ) {
            if ($Fixture) { Add-FakePolicy $Fixture @{ PolicyName = $script:Cipp } }
            if ($script:Portal.Policies.Count -gt 1) { $script:Portal.Policies.RemoveAt(1) }
            Invoke-Refresh
            $script:Portal.Lag = 2

            (Invoke-Engine -Categories 'Tasteless').Outcome | Should -Be 'Remediated'
            $Writes = @(Get-Write).Count
            Invoke-Refresh

            (Invoke-Engine -Categories 'Tasteless').Outcome | Should -Be 'Compliant'
            @(Get-Write) | Should -HaveCount $Writes
        }

        It 'names the missing access, and claims no removal, when Defender forbids <Case>' -ForEach @(
            @{ Case = 'the change in place'; Fixture = 'list_all28'; Refused = @('PUT') }
            @{ Case = 'the delete and the create'; Fixture = 'list_two'; Refused = @('DELETE', 'POST') }
        ) {
            Add-FakePolicy $Fixture @{ PolicyName = $script:Cipp }
            if ($script:Portal.Policies.Count -gt 1) { $script:Portal.Policies.RemoveAt(1) }
            foreach ($Method in $Refused) { $script:Portal.Refuse[$Method] = @{ Status = 403; Content = $script:Wire.delete_missing } }

            (Invoke-Engine -Categories 'Tasteless').Status | Should -Be 'Error'

            Should -Invoke Set-CIPPBaselineResult -Times 1 -Exactly -ParameterFilter { $Detail -like '*Forbidden: the CIPP service account may not manage security settings*' -and $Detail -notlike '*was removed*' }
        }

        It 'creates nothing when the delete is refused for another reason' {
            Add-FakePolicy list_two @{ PolicyName = $script:Cipp }
            $script:Portal.Policies.RemoveAt(1)
            $script:Portal.Refuse['DELETE'] = @{ Status = 400; Content = $script:Wire.post_exists }

            (Invoke-Engine).Status | Should -Be 'Error'

            (Get-Write).Method | Should -Be 'DELETE'
        }

        It 'writes from the stored copy only, to the host it was collected from' {
            Add-FakePolicy list_all28 @{ PolicyName = $script:Cipp }
            Invoke-Refresh
            $script:Portal.Requests.Clear()

            $null = Invoke-Engine -Categories 'Gambling'

            @($script:Portal.Requests) | Should -HaveCount 1
            $script:Portal.Requests[0].Method | Should -Be 'PUT'
        }

        It 'writes once when the engine runs twice' {
            $First = Invoke-Engine
            $First.Outcome | Should -Be 'Remediated'
            $First.PendingVerification | Should -BeTrue
            $First.CacheType | Should -Be @('DefenderWebFiltering')

            # Before the refresh the stored copy is older than the write (the engine compares whole seconds)
            $script:Rows[$script:Tenant].Timestamp = [datetimeoffset]::UtcNow.AddSeconds(-5)
            (Invoke-Engine).Outcome | Should -Be 'Skipped-NoCache'
            Invoke-Refresh
            $Second = Invoke-Engine

            $Second.Status | Should -Be 'Compliant'
            $Second.Outcome | Should -Be 'Compliant'
            (Get-Write).Method | Should -Be 'POST'
        }

        It 'writes nothing on a forced run of a compliant tenant' {
            Add-FakePolicy list_all28 @{ PolicyName = $script:Cipp }

            $Result = Invoke-Engine -Force

            $Result.Status | Should -Be 'Compliant'
            @(Get-Write) | Should -HaveCount 0
        }

        It 'uses the categories a tenant override chose' {
            $null = Invoke-Engine -Categories 'Gambling', 'Weapons'

            ((Get-Write)[0].Body | ConvertFrom-Json).BlockedCategoryIds | Should -Be @(18, 47)
        }
    }

    Context 'grading by effect' {
        It 'is Compliant with no write when a policy made by hand blocks what is chosen, on <Plan>' -ForEach @(
            @{ Plan = 'Defender for Business'; Held = @{ MDE_SMB = $true } }
            @{ Plan = 'Plan 2'; Held = @{ WINDEFATP = $true } }
        ) {
            Mock Get-CIPPTenantCapabilities { [pscustomobject]$Held }
            Add-FakePolicy list_all28 @{ PolicyName = 'Block list' }

            $Result = Invoke-Engine

            $Result.Status | Should -Be 'Compliant'
            @(Get-Write) | Should -HaveCount 0
        }

        It 'counts two policies together, and judges no extra block in them' {
            Add-FakePolicy list_two_shared
            $script:Portal.Policies[1].BlockedCategoryIds = @(18, 78)

            $Result = Invoke-Engine -Categories 'Cults', 'Gambling'

            $Result.Status | Should -Be 'Compliant'
            @(Get-Write) | Should -HaveCount 0
        }

        It 'does not count a policy that only covers some device groups' {
            Add-FakePolicy list_all28 @{ PolicyName = 'Servers only'; RbacGroupIds = @(1) }
            Mock Get-CIPPTenantCapabilities { [pscustomobject]@{ WINDEFATP = $true } }

            $Result = Invoke-Engine

            $Result.Outcome | Should -Be 'Remediated'
            (Get-Write).Method | Should -Be 'POST'
        }

        It 'names the chosen categories that are not blocked and those CIPP blocks that are not chosen' {
            Add-FakePolicy list_all28 @{ PolicyName = $script:Cipp }

            $Result = Invoke-Engine -Categories 'Gambling', 'Weapons' -Remediate $false

            $Result.Status | Should -Be 'Drift'
            $Result.CurrentValue.notBlocked | Should -Be @('Gambling', 'Weapons')
            $Result.CurrentValue.blockedButNotSelected | Should -Be @('Cults')
            $Result.CurrentValue.PSObject.Properties.Name | Should -Not -Contain 'plan'
        }

        It 'holds its own policy to the choice even when another policy covers it' {
            Add-FakePolicy list_all28 @{ PolicyName = 'Block list'; BlockedCategoryIds = @(18) }
            Add-FakePolicy list_all28 @{ PolicyName = $script:Cipp }

            $null = Invoke-Engine -Categories 'Gambling'

            (Get-Write).Method | Should -Be 'PUT'
            (Get-Own).BlockedCategoryIds | Should -Be @(18)
        }
    }

    Context 'another policy is in the way' {
        It 'is a conflict that names the policy on Defender for Business, with nothing written' {
            Add-FakePolicy list_all28 @{ PolicyName = 'Block list' }

            $Result = Invoke-Engine -Categories 'Gambling'

            $Result.Status | Should -Be 'Error'
            $Result.Remediated | Should -BeFalse
            $Result.CurrentValue.otherPolicy | Should -BeLike "'Block list' does not block*Defender for Business allows one policy*Web Content Filtering."
            @(Get-Write) | Should -HaveCount 0
            Should -Invoke Set-CIPPBaselineResult -Times 1 -Exactly -ParameterFilter { $Detail -like "Error: 'Block list'*" }
        }

        It 'adds its policy beside it where the tenant may have several' {
            Mock Get-CIPPTenantCapabilities { [pscustomobject]@{ WINDEFATP = $true } }
            Add-FakePolicy list_all28 @{ PolicyName = 'Block list' }

            (Invoke-Engine -Categories 'Gambling').Outcome | Should -Be 'Remediated'

            (Get-Write).Method | Should -Be 'POST'
            $script:Portal.Policies | Should -HaveCount 2
            $script:Portal.Policies[0].PolicyName | Should -Be 'Block list'
        }

        It 'treats the same name in another letter case as somebody else''s policy' {
            Add-FakePolicy list_all28 @{ PolicyName = 'cipp web content filtering' }

            $Result = Invoke-Engine -Categories 'Gambling'

            $Result.CurrentValue.otherPolicy | Should -BeLike "'cipp web content filtering'*"
            @(Get-Write) | Should -HaveCount 0
        }

        It 'leaves a policy with a trailing zero-width space in its name alone' {
            Add-FakePolicy list_both @{ PolicyName = "$($script:Cipp)`u{200B}" }

            $Result = Invoke-Engine -Categories 'Gambling'

            $Result.CurrentValue.otherPolicy | Should -BeLike '*Defender for Business allows one policy*'
            @(Get-Write) | Should -HaveCount 0
        }

        It 'takes the one policy rule from the stored copy, and asks nothing while it compares' {
            Add-FakePolicy list_all28 @{ PolicyName = 'Block list' }
            Invoke-Refresh
            $script:Portal.Requests.Clear()
            Mock Get-CIPPTenantCapabilities { throw 'the licence cache is old and would be read again' }

            $State = Get-CIPPBaselineDefenderWebContentFilteringState -Item ([pscustomobject]@{ Variables = [pscustomobject]@{ blockedCategories = 'Gambling' } }) -TenantFilter $script:Tenant

            $State.Current.otherPolicy | Should -BeLike "'Block list' does not block*"
            @($State.Current.plan) | Should -HaveCount 0
            $script:Portal.Requests | Should -HaveCount 0
            Should -Invoke Get-CIPPTenantCapabilities -Times 1 -Exactly -Because 'only the collection before it reads the licences'
        }

        It 'records no data, not a guess, when the licences could not be read' {
            Add-FakePolicy list_all28 @{ PolicyName = 'Block list' }
            Mock Get-CIPPTenantCapabilities { throw 'subscribedSkus failed' }
            Invoke-Refresh

            $State = Get-CIPPBaselineDefenderWebContentFilteringState -Item ([pscustomobject]@{ Variables = [pscustomobject]@{ blockedCategories = 'Gambling' } }) -TenantFilter $script:Tenant

            $State.Current | Should -BeNullOrEmpty
            $State.NoDataReason | Should -BeLike '*subscribedSkus failed*'
        }
    }

    Context 'the stored copy' {
        It 'is never Compliant and never missing when the read failed' {
            Add-FakePolicy list_all28 @{ PolicyName = $script:Cipp }
            Invoke-Refresh
            $script:Portal.Hosts = @()
            Invoke-Refresh
            $script:Portal.Requests.Clear()

            $Result = Invoke-Engine

            $Result.Status | Should -Be 'Error'
            $Result.CurrentValue | Should -BeNullOrEmpty
            @(Get-Write) | Should -HaveCount 0
            Should -Invoke Set-CIPPBaselineResult -Times 0 -Exactly -ParameterFilter { $Result.Status -eq 'Compliant' }
            Should -Invoke Set-CIPPBaselineResult -ParameterFilter { $Detail -like "Error: CIPP could not read*did not return this tenant's policies*" }
        }

        It 'answers with a reason when the policies were never read' {
            $State = Get-CIPPBaselineDefenderWebContentFilteringState -Item ([pscustomobject]@{ Variables = [pscustomobject]@{ blockedCategories = @('Cults') } }) -TenantFilter $script:Tenant

            $State.Current | Should -BeNullOrEmpty
            $State.NoDataReason | Should -BeLike '*have not been collected*'
        }

        It 'collects a tenant that has no stored copy' {
            $null = Invoke-Engine -Remediate $false

            @(Get-Read).Count | Should -BeGreaterThan 0
            (Get-FakeRow $script:Tenant).status | Should -Be 'ok'
        }

        It 'collects again when the stored copy is older than three hours, and not before' -ForEach @(
            @{ Age = 2; Reads = 0 }
            @{ Age = 4; Reads = 1 }
        ) {
            Invoke-Refresh
            $script:Rows[$script:Tenant].Timestamp = [datetimeoffset]::UtcNow.AddHours(-$Age)
            $script:Portal.Requests.Clear()

            $null = Invoke-Engine -Remediate $false

            @(Get-Read) | Should -HaveCount $Reads
        }
    }

    Context 'settings' {
        It 'is a configuration error with no category chosen, and writes nothing' {
            $Result = Invoke-Engine -Categories @()

            $Result.Outcome | Should -Be 'Error'
            @(Get-Write) | Should -HaveCount 0
            $State = Get-CIPPBaselineDefenderWebContentFilteringState -Item ([pscustomobject]@{ Variables = [pscustomobject]@{ blockedCategories = @() } }) -TenantFilter $script:Tenant
            $State.ConfigError | Should -BeTrue
        }

        It 'refuses <Name> as a category to block' -ForEach @(@{ Name = 'Parked domains' }, @{ Name = 'Something else' }) {
            $State = Get-CIPPBaselineDefenderWebContentFilteringState -Item ([pscustomobject]@{ Variables = [pscustomobject]@{ blockedCategories = @($Name) } }) -TenantFilter $script:Tenant

            $State.ConfigError | Should -BeTrue
            $State.NoDataReason | Should -BeLike "'$Name' is not*"
        }

        It 'offers the categories of the list that may be blocked, stored by name and labelled with their group' {
            $Categories = Get-Content (Join-Path $script:RepoRoot 'Config/DefenderWebFilteringCategories.json') -Raw | ConvertFrom-Json
            $Categories | Should -HaveCount 28
            @($Categories.id | Sort-Object) | Should -Be $script:All28
            $Offered = $Categories.Where({ $_.blockable })
            $Options = $script:Definition.variables.blockedCategories.options
            @($Options.value) | Should -Be @($Offered.name)
            @($Options.label) | Should -Be @($Offered | ForEach-Object { "$($_.group): $($_.name)" })
            @($Categories.Where({ -not $_.blockable }).group | Select-Object -Unique) | Should -Be @('Uncategorized')
        }

        It 'runs on any Defender for Endpoint plan and offers no audit-only mode, device groups or replace' {
            @($script:Definition.requiredCapabilities) | Should -Be @('MDE_SMB', 'WINDEFATP', 'MDE_LITE')
            @($script:Definition.variables.PSObject.Properties.Name) | Should -Be @('blockedCategories')
            $script:Definition.variables.blockedCategories.required | Should -BeTrue
        }

        It 'tells the technician what else a policy needs to take effect' {
            foreach ($Fact in 'Web content filtering is on in the Defender portal', 'SmartScreen', 'network protection is in block mode', 'third-party antivirus', 'two hours', 'Global Secure Access') {
                $script:Definition.helpText | Should -BeLike "*$Fact*"
            }
        }
    }
}

Describe 'DefenderWebContentFiltering reads only the cache' {
    It 'calls no read of Microsoft in the hook or the executor' {
        $Reads = @(foreach ($Path in $script:HookPath, $script:ExecutorPath) {
                $Ast = [System.Management.Automation.Language.Parser]::ParseFile($Path, [ref]$null, [ref]$null)
                foreach ($Command in $Ast.FindAll({ param($n) $n -is [System.Management.Automation.Language.CommandAst] }, $true)) {
                    $Name = $Command.GetCommandName()
                    if ($Name -match '^(New-GraphGetRequest|New-GraphBulkRequest|New-ExoRequest|New-ExoBulkRequest|Get-CIPPDefenderWebFilteringPolicy|Get-CIPPDefenderPortalHost|Get-CIPPDefenderIndicator|Get-GraphRequestList|Invoke-RestMethod|Invoke-WebRequest|Invoke-CIPPRestMethod|Test-Connection|Set-CIPPDBCacheDefenderWebFiltering)$') { $Name }
                }
            })
        $Reads | Should -BeNullOrEmpty
    }
}
