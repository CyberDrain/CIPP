BeforeAll {
    $RepoRoot = Split-Path -Parent (Split-Path -Parent (Split-Path -Parent $PSCommandPath))
    Add-Type -Path (Join-Path $RepoRoot 'Shared/CIPPSharp/bin/CIPPSharp.dll') -ErrorAction SilentlyContinue

    class HttpResponseContext {
        [int]$StatusCode
        [object]$Body
    }

    function Get-CippTable { param($tablename) @{ TableName = $tablename } }
    function Get-CIPPAzDataTableEntity { param($TableName, $Filter) }
    function Add-CIPPAzDataTableEntity { param($TableName, $Entity, [switch]$Force) }
    function Remove-CIPPAzDataTableEntity { param($TableName, $Entity, [switch]$Force) }
    function Write-LogMessage { param($headers, $API, $tenant, $message, $Sev, $LogData) }
    function Get-CippException { param($Exception) [pscustomobject]@{ NormalizedError = $Exception.Exception.Message } }
    function Test-CippTemplateWriteAccess { $true }
    function Get-CIPPDefenderDetectionRule { param($TenantFilter) }
    foreach ($Helper in 'Get-CippErrorStatusCode.ps1', 'ConvertTo-CIPPODataFilterValue.ps1', 'ConvertTo-CIPPDefenderAlertContent.ps1', 'Resolve-CIPPDefenderDetectionRuleTemplate.ps1') {
        . (Get-ChildItem -Path (Join-Path $RepoRoot 'Modules') -Recurse -Filter $Helper -File | Select-Object -First 1 -ExpandProperty FullName)
    }

    $script:Root = Join-Path $RepoRoot 'Modules/CIPPHTTP/Public/Entrypoints/HTTP Functions/Security/Defender'
    foreach ($File in 'Invoke-AddDefenderDetectionRuleTemplate', 'Invoke-EditDefenderDetectionRuleTemplate', 'Invoke-ListDefenderDetectionRuleTemplates', 'Invoke-RemoveDefenderDetectionRuleTemplate') {
        . ([ScriptBlock]::Create("using namespace System.Net`n" + (Get-Content -LiteralPath (Join-Path $script:Root "$File.ps1") -Raw)))
    }

    $script:TemplateId = '11111111-2222-3333-4444-555555555555'
    $script:Plain = "DeviceProcessEvents`n| where FileName =~ `"x.exe`""
    $script:Device = [pscustomobject]@{ hosts = @([pscustomobject]@{ deviceIdColumn = 'DeviceId' }) }

    function New-Body([hashtable]$Extra = @{}) {
        $Body = @{
            displayName      = ' Role assigned '
            alertTitle       = ' Privileged role assigned '
            alertDescription = 'A privileged role was assigned.'
            severity         = 'medium'
            frequency        = 'PT1H'
            queryText        = 'CloudAppEvents | project Timestamp, ReportId, AccountObjectId'
            tactics          = @([pscustomobject]@{ tactic = 'PrivilegeEscalation'; techniques = @([pscustomobject]@{ technique = 'T1098'; subTechniques = @('T1098.003') }) })
            entityMappings   = [pscustomobject]@{ accounts = @([pscustomobject]@{ aadUserIdColumn = 'AccountObjectId' }) }
        }
        foreach ($Key in $Extra.Keys) { $Body[$Key] = $Extra[$Key] }
        $Body
    }
    function Invoke-Template($Name, $Body, $Query = @{}) {
        & $Name -Request ([pscustomobject]@{ Params = @{ CIPPEndpoint = $Name -replace '^Invoke-' }; Headers = @{}; Query = [pscustomobject]$Query; Body = [pscustomobject]$Body })
    }
    function Get-Saved { $script:Saved.JSON | ConvertFrom-Json -Depth 20 }
    function New-Row($Id, $Name, $Title, $Extra = @{}) {
        $Json = @{ displayName = $Name; alertTitle = $Title; frequency = 'PT3H'; tactics = @(@{ tactic = 'PrivilegeEscalation'; techniques = @() }, @{ tactic = 'Execution'; techniques = @() }) }
        foreach ($Key in $Extra.Keys) { $Json[$Key] = $Extra[$Key] }
        [pscustomobject]@{ PartitionKey = 'DefenderDetectionRuleTemplate'; RowKey = $Id; JSON = (ConvertTo-Json $Json -Depth 10) }
    }
    # What the reader returns for a rule a technician made in the portal.
    function New-Rule([hashtable]$Extra = @{}) {
        $Rule = @{
            id                 = 'portal-7d8f1c3a'
            displayName        = 'Portal rule'
            alertTitle         = 'Portal alert'
            alertDescription   = 'Made in the portal.'
            severity           = 'high'
            frequency          = 'PT1H'
            queryText          = 'EmailEvents | project Timestamp, ReportId, RecipientEmailAddress'
            tactics            = @([pscustomobject]@{ tactic = 'Execution'; techniques = @() })
            entityMappings     = [pscustomobject]@{ mailboxes = @([pscustomobject]@{ primaryAddressColumn = 'RecipientEmailAddress' }) }
            automaticActions   = $false
        }
        foreach ($Key in $Extra.Keys) { $Rule[$Key] = $Extra[$Key] }
        $Rule
    }
}

Describe 'Defender custom detection template endpoints' {
    BeforeEach {
        $script:Saved = $null
        $script:Rows = @()
        Mock Write-LogMessage {}
        Mock Add-CIPPAzDataTableEntity { $script:Saved = $Entity }
        Mock Remove-CIPPAzDataTableEntity {}
        Mock Get-CIPPAzDataTableEntity {
            if ($Filter -match "RowKey eq '([^']+)'") { $script:Rows.Where({ $_.RowKey -eq $Matches[1] }) } else { $script:Rows }
        }
        Mock Get-CIPPDefenderDetectionRule { New-Rule }
    }

    Context 'Add from the fields' {
        It 'saves the trimmed template and reads nothing from a tenant' {
            $Response = Invoke-Template 'Invoke-AddDefenderDetectionRuleTemplate' (New-Body)
            $Response.StatusCode | Should -Be 200
            $script:Saved.PartitionKey | Should -BeExactly 'DefenderDetectionRuleTemplate'
            $Template = Get-Saved
            $Template.displayName | Should -BeExactly 'Role assigned'
            $Template.alertTitle | Should -BeExactly 'Privileged role assigned'
            @($Template.tactics).Count | Should -Be 1
            $Template.entityMappings.accounts[0].aadUserIdColumn | Should -BeExactly 'AccountObjectId'
            Should -Invoke Get-CIPPDefenderDetectionRule -Times 0 -Exactly
            Should -Invoke Write-LogMessage -Times 1 -Exactly -ParameterFilter { $Sev -eq 'Info' -and $tenant -eq 'Global' }
        }

        It 'refuses <Case> with 400 and saves nothing' -ForEach @(
            @{ Case = 'response actions'; Extra = @{ automatedActions = [pscustomobject]@{ disableUsers = @([pscustomobject]@{ accountSidColumn = 'x' }) } } }
            @{ Case = 'a device scope'; Extra = @{ organizationalScope = [pscustomobject]@{ deviceGroups = @('Servers') } } }
            @{ Case = 'no tactic'; Extra = @{ tactics = @() } }
            @{ Case = 'another frequency'; Extra = @{ frequency = 'PT2H' } }
        ) {
            $Response = Invoke-Template 'Invoke-AddDefenderDetectionRuleTemplate' (New-Body $Extra)
            $Response.StatusCode | Should -Be 400
            Should -Invoke Add-CIPPAzDataTableEntity -Times 0 -Exactly
            Should -Invoke Write-LogMessage -Times 1 -Exactly -ParameterFilter { $Sev -eq 'Warning' }
        }

        It 'refuses a <What> another template uses' -ForEach @(
            @{ What = 'name'; Name = 'ROLE ASSIGNED'; Title = 'Other' }
            @{ What = 'alert title'; Name = 'Other'; Title = 'privileged role assigned' }
        ) {
            $script:Rows = @(New-Row $script:TemplateId $Name $Title)
            $Response = Invoke-Template 'Invoke-AddDefenderDetectionRuleTemplate' (New-Body)
            $Response.StatusCode | Should -Be 400
            $Response.Body.Results | Should -BeLike '*already uses*'
            Should -Invoke Add-CIPPAzDataTableEntity -Times 0 -Exactly
        }

        It 'saves a plain query that picks no columns, though it names neither Timestamp, ReportId nor the mapped column' {
            $Response = Invoke-Template 'Invoke-AddDefenderDetectionRuleTemplate' (New-Body @{ queryText = $script:Plain; entityMappings = $script:Device })
            $Response.StatusCode | Should -Be 200
            (Get-Saved).queryText | Should -BeExactly $script:Plain
        }

        It 'refuses a query that names no ReportId, which Microsoft would accept' {
            $Response = Invoke-Template 'Invoke-AddDefenderDetectionRuleTemplate' (New-Body @{ queryText = 'CloudAppEvents | project Timestamp, AccountObjectId' })
            $Response.StatusCode | Should -Be 400
            $Response.Body.Results | Should -BeLike '*Timestamp and ReportId*'
            Should -Invoke Add-CIPPAzDataTableEntity -Times 0 -Exactly
        }
    }

    Context 'Save from a tenant' {
        BeforeAll {
            $Fixture = Get-Content (Join-Path $RepoRoot 'Tests/Fixtures/DefenderDetectionRules/rich.json') -Raw | ConvertFrom-Json
            . (Join-Path $RepoRoot 'Modules/CIPPCore/Public/GraphHelper/New-GraphGetRequest.ps1')
            Mock New-GraphGetRequest { $Fixture.answer }
            . (Join-Path $RepoRoot 'Modules/CIPPCore/Public/Get-CIPPDefenderDetectionRule.ps1')
            $script:ReadRule = Get-CIPPDefenderDetectionRule -TenantFilter 'contoso.com'
        }

        It 'saves the entity mappings returned by the rule reader' {
            Mock Get-CIPPDefenderDetectionRule { $script:ReadRule }
            $Response = Invoke-Template 'Invoke-AddDefenderDetectionRuleTemplate' @{ tenantFilter = 'contoso.com'; ruleId = $Fixture.answer.id }
            $Response.StatusCode | Should -Be 200 -Because $Response.Body.Results
            $Mappings = (Get-Saved).entityMappings
            $Mappings.mailboxes[0].primaryAddressColumn | Should -BeExactly 'RecipientEmailAddress'
            $Mappings.mailMessages[0].networkMessageIdColumn | Should -BeExactly 'NetworkMessageId'
        }

        It 'saves a portal rule whose plain query picks no columns' {
            Mock Get-CIPPDefenderDetectionRule { New-Rule @{ queryText = $script:Plain; entityMappings = $script:Device } }
            $Response = Invoke-Template 'Invoke-AddDefenderDetectionRuleTemplate' @{ tenantFilter = 'contoso.com'; ruleId = 'portal-7d8f1c3a' }
            $Response.StatusCode | Should -Be 200
            (Get-Saved).queryText | Should -BeExactly $script:Plain
        }

        It 'saves the rule as it is' {
            $Response = Invoke-Template 'Invoke-AddDefenderDetectionRuleTemplate' @{ tenantFilter = 'contoso.com'; ruleId = 'portal-7d8f1c3a' }
            $Response.StatusCode | Should -Be 200
            $Template = Get-Saved
            $Template.displayName | Should -BeExactly 'Portal rule'
            $Template.queryText | Should -BeExactly 'EmailEvents | project Timestamp, ReportId, RecipientEmailAddress'
            $Template.entityMappings.mailboxes[0].primaryAddressColumn | Should -BeExactly 'RecipientEmailAddress'
            $Response.Body.Results | Should -BeLike '*contoso.com reports a conflict until you remove that rule*'
            Should -Invoke Get-CIPPDefenderDetectionRule -Times 1 -Exactly -ParameterFilter { $TenantFilter -ceq 'contoso.com' }
            Should -Invoke Write-LogMessage -Times 1 -Exactly -ParameterFilter { $Sev -eq 'Info' -and $tenant -ceq 'contoso.com' }
        }

        It 'leaves out the automatic actions and device scope, and names them' {
            Mock Get-CIPPDefenderDetectionRule { New-Rule @{ automatedActionNames = @('isolateDevices', 'somethingMicrosoftAddsLater'); deviceGroups = @('Servers', 'Kiosks') } }
            $Response = Invoke-Template 'Invoke-AddDefenderDetectionRuleTemplate' @{ tenantFilter = 'contoso.com'; ruleId = 'portal-7d8f1c3a' }
            $Response.StatusCode | Should -Be 200
            $Response.Body.Results | Should -BeLike '*automatic actions (isolate devices, something microsoft adds later)*'
            $Response.Body.Results | Should -BeLike '*device scope (Servers, Kiosks)*'
            $Saved = Get-Saved
            $Saved.PSObject.Properties.Name | Should -Not -Contain 'automatedActionNames'
            $Saved.PSObject.Properties.Name | Should -Not -Contain 'deviceGroups'
        }

        It 'answers 404 for a rule that is gone' {
            $Response = Invoke-Template 'Invoke-AddDefenderDetectionRuleTemplate' @{ tenantFilter = 'contoso.com'; ruleId = 'gone' }
            $Response.StatusCode | Should -Be 404
            $Response.Body.Results | Should -BeLike '*no longer exists in contoso.com*'
            Should -Invoke Add-CIPPAzDataTableEntity -Times 0 -Exactly
        }

        It 'refuses <Case> with 400 and reads nothing' -ForEach @(
            @{ Case = 'no tenant'; Body = @{ ruleId = 'a' } }
            @{ Case = 'All Tenants'; Body = @{ ruleId = 'a'; tenantFilter = 'AllTenants' } }
            @{ Case = 'an id that is a path'; Body = @{ ruleId = '../a'; tenantFilter = 'contoso.com' } }
        ) {
            (Invoke-Template 'Invoke-AddDefenderDetectionRuleTemplate' $Body).StatusCode | Should -Be 400
            Should -Invoke Get-CIPPDefenderDetectionRule -Times 0 -Exactly
        }

        It 'answers 500 with the reason when the tenant cannot be read' {
            Mock Get-CIPPDefenderDetectionRule { throw "CIPP can't read this tenant's custom detections yet." }
            $Response = Invoke-Template 'Invoke-AddDefenderDetectionRuleTemplate' @{ tenantFilter = 'contoso.com'; ruleId = 'a' }
            $Response.StatusCode | Should -Be 500
            $Response.Body.Results | Should -BeLike "*CIPP can't read*"
            Should -Invoke Write-LogMessage -Times 1 -Exactly -ParameterFilter { $Sev -eq 'Error' }
        }
    }

    Context 'Edit, list and delete' {
        BeforeEach {
            $script:Rows = @(
                New-Row $script:TemplateId 'Role assigned' 'Privileged role assigned'
                New-Row '99999999-2222-3333-4444-555555555555' 'Other rule' 'Other alert'
            )
        }

        It 'replaces a template that keeps its own name, and overwrites the row' {
            $Response = Invoke-Template 'Invoke-EditDefenderDetectionRuleTemplate' (New-Body @{ GUID = $script:TemplateId })
            $Response.StatusCode | Should -Be 200
            $script:Saved.RowKey | Should -Be $script:TemplateId
            (Get-Saved).frequency | Should -BeExactly 'PT1H'
        }

        It 'refuses the name of another template' {
            $Response = Invoke-Template 'Invoke-EditDefenderDetectionRuleTemplate' (New-Body @{ GUID = $script:TemplateId; displayName = 'Other rule' })
            $Response.StatusCode | Should -Be 400
            Should -Invoke Add-CIPPAzDataTableEntity -Times 0 -Exactly
        }

        It 'answers <Status> for <Case>' -ForEach @(
            @{ Case = 'no GUID'; Extra = @{}; Status = 400 }
            @{ Case = 'an ID that is not a GUID'; Extra = @{ GUID = "x' or '1" }; Status = 400 }
            @{ Case = 'an unknown template'; Extra = @{ GUID = '00000000-0000-0000-0000-000000000001' }; Status = 404 }
        ) {
            (Invoke-Template 'Invoke-EditDefenderDetectionRuleTemplate' (New-Body $Extra)).StatusCode | Should -Be $Status
            Should -Invoke Add-CIPPAzDataTableEntity -Times 0 -Exactly
        }

        It 'lists every template with a readable schedule and its tactics' {
            $Response = Invoke-Template 'Invoke-ListDefenderDetectionRuleTemplates' @{}
            $Response.StatusCode | Should -Be 200
            @($Response.Body).Count | Should -Be 2
            $Response.Body[0].GUID | Should -Be $script:TemplateId
            $Response.Body[0].runs | Should -BeExactly 'Every 3 hours'
            $Response.Body[0].tacticNames | Should -BeExactly 'Privilege Escalation, Execution'
        }

        It 'lists one template by ID' {
            $Response = Invoke-Template 'Invoke-ListDefenderDetectionRuleTemplates' @{} @{ ID = '99999999-2222-3333-4444-555555555555' }
            @($Response.Body).GUID | Should -Be @('99999999-2222-3333-4444-555555555555')
        }

        It 'returns 500 when the table cannot be read' {
            Mock Get-CIPPAzDataTableEntity { throw 'storage down' }
            (Invoke-Template 'Invoke-ListDefenderDetectionRuleTemplates' @{}).StatusCode | Should -Be 500
        }

        It 'deletes the template and says its rules stay' {
            $Response = Invoke-Template 'Invoke-RemoveDefenderDetectionRuleTemplate' @{ ID = $script:TemplateId }
            $Response.StatusCode | Should -Be 200
            $Response.Body.Results | Should -BeLike "*'Role assigned'. Rules it already created stay in the tenants*"
            Should -Invoke Remove-CIPPAzDataTableEntity -Times 1 -Exactly
        }

        It 'answers 404 for an unknown template' {
            (Invoke-Template 'Invoke-RemoveDefenderDetectionRuleTemplate' @{ ID = '00000000-0000-0000-0000-000000000001' }).StatusCode | Should -Be 404
            Should -Invoke Remove-CIPPAzDataTableEntity -Times 0 -Exactly
        }
    }

    Context 'starting points' {
        It 'saves every starting query of the form' {
            $Starters = Get-Content (Join-Path $RepoRoot '../frontend/src/data/DefenderDetectionRuleStarters.json') -Raw | ConvertFrom-Json -Depth 20
            @($Starters.rules).Count | Should -Be 3
            foreach ($Starter in $Starters.rules) {
                $Response = Invoke-Template 'Invoke-AddDefenderDetectionRuleTemplate' $Starter.template
                $Response.StatusCode | Should -Be 200
                $Response.Body.Results | Should -BeExactly "Saved custom detection template '$($Starter.label)'."
                $Starter.source | Should -BeLike 'https://github.com/Azure/Azure-Sentinel/blob/930df48470584d6400b46e63734f06ed34ae4021/*'
            }
            $Starters.license | Should -BeLike '*Copyright (c) Microsoft Corporation*'
        }
    }

    Context 'roles' {
        It 'declares <Role> on <Name>' -ForEach @(
            @{ Name = 'Invoke-AddDefenderDetectionRuleTemplate'; Role = 'Security.Defender.ReadWrite'; Kind = 'Entrypoint' }
            @{ Name = 'Invoke-EditDefenderDetectionRuleTemplate'; Role = 'Security.Defender.ReadWrite'; Kind = 'Entrypoint,AnyTenant' }
            @{ Name = 'Invoke-RemoveDefenderDetectionRuleTemplate'; Role = 'Security.Defender.ReadWrite'; Kind = 'Entrypoint,AnyTenant' }
            @{ Name = 'Invoke-ListDefenderDetectionRuleTemplates'; Role = 'Security.Defender.Read'; Kind = 'Entrypoint,AnyTenant' }
        ) {
            $Source = Get-Content -LiteralPath (Join-Path $script:Root "$Name.ps1") -Raw
            $Source -match '\.FUNCTIONALITY\s*\r?\n\s*(\S+)' | Should -BeTrue
            $Matches[1] | Should -BeExactly $Kind
            $Source -match '\.ROLE\s*\r?\n\s*(\S+)' | Should -BeTrue
            $Matches[1] | Should -BeExactly $Role
        }

        It 'is offered in repository catalogues under its own folder' {
            $Path = Join-Path $RepoRoot 'Modules/CIPPHTTP/Public/Entrypoints/HTTP Functions/Tools/GitHub/Invoke-ListCommunityRepoTemplates.ps1'
            Get-Content -LiteralPath $Path -Raw | Should -Match "'DefenderDetectionRuleTemplate'"
        }
    }
}
