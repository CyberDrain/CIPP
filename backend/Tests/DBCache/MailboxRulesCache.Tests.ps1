# Deleting a tenant's last inbox rule has to empty the cached report, but only when every mailbox answered:
# New-ExoBulkRequest reports a failed mailbox as an error row, or leaves it out, instead of throwing.

BeforeAll {
    $RepoRoot = Split-Path -Parent (Split-Path -Parent (Split-Path -Parent $PSCommandPath))
    $Triggers = Join-Path $RepoRoot 'Modules/CIPPActivityTriggers/Public/Entrypoints/Activity Triggers'
    . (Join-Path $Triggers 'Push-GetMailboxRulesBatch.ps1')
    . (Join-Path $Triggers 'Push-StoreMailboxRules.ps1')

    function New-ExoBulkRequest { param($tenantid, $cmdletArray, $MaxConcurrency) }
    # Not a Pester mock: those never fire for an empty pipeline
    function Add-CIPPDbItem {
        param($TenantFilter, $Type, [Parameter(ValueFromPipeline)]$InputObject, [switch]$AddCount, [switch]$ClearOnEmpty)
        process { if ($InputObject) { $script:Stored.Add($InputObject) } }
        end { $script:Writes.Add(@{ Type = $Type; AddCount = [bool]$AddCount; ClearOnEmpty = [bool]$ClearOnEmpty }) }
    }
    function Write-LogMessage { param([Parameter(ValueFromRemainingArguments)]$Rest) }
    function Get-CippException { param($Exception) }

    # The orchestrator hands batch results over as JSON
    function Invoke-RulesRun ([string[][]]$Batches) {
        $Results = @(foreach ($Mailboxes in $Batches) {
                $Result = Push-GetMailboxRulesBatch -Item @{ TenantFilter = 'contoso.com'; Mailboxes = $Mailboxes }
                , (ConvertTo-Json -InputObject $Result -Depth 10 | ConvertFrom-Json -NoEnumerate)
            })
        Push-StoreMailboxRules -Item @{ Parameters = @{ TenantFilter = 'contoso.com' }; Results = $Results }
    }
}

Describe 'Mailbox rules cache' {
    BeforeEach {
        $script:Stored = [System.Collections.Generic.List[object]]::new()
        $script:Writes = [System.Collections.Generic.List[object]]::new()
        Mock New-ExoBulkRequest {
            foreach ($Cmdlet in $cmdletArray) {
                switch -Wildcard ($Cmdlet.OperationGuid) {
                    'rule*' { [pscustomobject]@{ Identity = "$_\1"; Name = 'Forward'; OperationGuid = $_ } }
                    'error*' { [pscustomobject]@{ error = 'Mailbox is busy'; target = ''; OperationGuid = $_ } }
                    'missing*' { }
                    default { [pscustomobject]@{ Success = $true; OperationGuid = $_ } }
                }
            }
        }
    }

    It 'clears the cache when every mailbox answered and none has a rule' {
        Invoke-RulesRun @('a@contoso.com', 'b@contoso.com'), @('c@contoso.com')

        $script:Writes.Count | Should -Be 1
        $script:Writes[0].Type | Should -Be 'MailboxRules'
        $script:Writes[0].AddCount | Should -BeTrue
        $script:Writes[0].ClearOnEmpty | Should -BeTrue
        $script:Stored.Count | Should -Be 0
    }

    It 'leaves the cache and its count alone when no rule came back and <_> could not be read' -ForEach @('error@contoso.com', 'missing@contoso.com') {
        Invoke-RulesRun @('a@contoso.com', $_), @('c@contoso.com')

        $script:Writes.Count | Should -Be 0
    }

    It 'stores only rules when some mailboxes could not be read' {
        Invoke-RulesRun @('rule@contoso.com', 'error@contoso.com'), @('missing@contoso.com')

        @($script:Stored).Count | Should -Be 1
        $script:Stored[0].Name | Should -Be 'Forward'
        $script:Stored[0].UserPrincipalName | Should -Be 'rule@contoso.com'
    }
}
