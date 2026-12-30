function Push-GetMailboxRulesBatch {
    <#
    .SYNOPSIS
        Caches mailbox rules for a batch of mailboxes

    .PARAMETER InputObject
        The batch object containing TenantFilter and Mailboxes array
    #>
    [CmdletBinding()]
    param($Item)

    $TenantFilter = $Item.TenantFilter
    $Mailboxes = $Item.Mailboxes
    $BatchNumber = $Item.BatchNumber
    $TotalBatches = $Item.TotalBatches
    $QueueId = $Item.QueueId

    try {
        Write-Information "Processing mailbox rules batch $BatchNumber/$TotalBatches for tenant $TenantFilter with $($Mailboxes.Count) mailboxes"

        # Build bulk request for mailbox rules
        $Request = $Mailboxes | ForEach-Object {
            @{
                OperationGuid = $_
                CmdletInput   = @{
                    CmdletName = 'Get-InboxRule'
                    Parameters = @{
                        Mailbox = $_
                    }
                }
            }
        }

        $Results = @(New-ExoBulkRequest -tenantid $TenantFilter -cmdletArray @($Request) -MaxConcurrency 16)
        $Rules = $Results.Where({ $_.Identity })

        Write-Information "Retrieved $($Rules.Count) rules from batch $BatchNumber/$TotalBatches"

        # Add metadata and return for aggregation
        if (($Rules | Measure-Object).Count -gt 0) {
            $RulesWithMetadata = foreach ($Rule in $Rules) {
                $Props = $Rule.PSObject.Properties
                $Props.Remove('Tenant'); $Props.Add([psnoteproperty]::new('Tenant', $TenantFilter))
                $Props.Remove('UserPrincipalName'); $Props.Add([psnoteproperty]::new('UserPrincipalName', $Rule.OperationGuid))
                $Rule
            }
            return , $RulesWithMetadata
        } else {
            # A mailbox that could not be read comes back as an error row, or not at all, and looks like one without rules
            $Answered = [System.Collections.Generic.HashSet[string]]::new([string[]]@($Results.Where({ -not $_.error }).OperationGuid), [System.StringComparer]::OrdinalIgnoreCase)
            $Unread = @($Mailboxes).Where({ -not $Answered.Contains($_) }).Count
            # Tells Push-StoreMailboxRules that this batch does not prove the tenant has no rules
            if ($Unread -gt 0) { return , @([PSCustomObject]@{ UnreadMailboxes = $Unread }) }

            Write-Information "No rules found in batch $BatchNumber/$TotalBatches"
            return , @()
        }

    } catch {
        Write-LogMessage -API 'CIPPDBCache' -tenant $TenantFilter -message "Failed to process mailbox rules batch $BatchNumber/$TotalBatches : $($_.Exception.Message)" -sev Error -LogData (Get-CippException -Exception $_)
        throw
    }
}
