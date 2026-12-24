function Set-CIPPAutoSensitivityLabelPolicy {
    <#
    .SYNOPSIS
        Sends the writes that Compare-CIPPAutoSensitivityLabelPolicy worked out for an auto-labeling policy, in order.
    .DESCRIPTION
        Never reads from Microsoft. Sends each write once, logs each one that succeeds and stops at the first that fails, so a policy created with a rule that Microsoft refused is reported as exactly that. Only the cmdlets and parameters the compare produces are sent: a policy is created in simulation, an existing policy only gains locations, rules and settings, and its mode is only ever set back to simulation. A simulation can be started. Every write is checked before the first is sent. AdvancedRule is sent as JSON text and is never run through variable replacement.
        Returns Done (what was written, in words) and Failure (the plain reason the first failed write was refused, or $null).
    .FUNCTIONALITY
        Internal
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)] [string] $TenantFilter,
        [Parameter(Mandatory)] $Comparison,
        [Parameter(Mandatory)] [string] $APIName,
        $Headers
    )

    $Allowed = @{
        'New-AutoSensitivityLabelPolicy' = @('Name', 'ApplySensitivityLabel', 'Mode', 'ExchangeLocation', 'SharePointLocation', 'OneDriveLocation', 'OverwriteLabel', 'ApplySensitivityLabelOverwriteWorkloads', 'Comment')
        'Set-AutoSensitivityLabelPolicy' = @('Identity', 'ApplySensitivityLabel', 'OverwriteLabel', 'ApplySensitivityLabelOverwriteWorkloads', 'AddExchangeLocation', 'AddSharePointLocation', 'AddOneDriveLocation', 'StartSimulation')
        'New-AutoSensitivityLabelRule'   = @('Name', 'Policy', 'Workload', 'AdvancedRule', 'Disabled')
        'Set-AutoSensitivityLabelRule'   = @('Identity', 'AdvancedRule', 'Disabled')
    }
    $Name = [string]$Comparison.Name
    $Refused = foreach ($Write in $Comparison.Writes) {
        if (-not $Allowed.ContainsKey([string]$Write.Cmdlet)) { "$($Write.Cmdlet) is not a write CIPP sends"; continue }
        foreach ($Key in $Write.Params.Keys) {
            $Value = $Write.Params[$Key]
            $BackToSimulation = $Key -eq 'Mode' -and $Write.Cmdlet -eq 'Set-AutoSensitivityLabelPolicy' -and "$Value" -eq 'TestWithoutNotifications'
            if ($Key -notin $Allowed[$Write.Cmdlet] -and -not $BackToSimulation) { "$($Write.Cmdlet) may not carry $Key"; continue }
            if ($Value -isnot [bool] -and [string]::IsNullOrWhiteSpace("$Value")) { "$($Write.Cmdlet) has no value for $Key"; continue }
            if ($Key -like '*Location' -and "$Value" -ne 'All') { "$($Write.Cmdlet) may only set $Key to All"; continue }
            if ($Key -eq 'Mode' -and "$Value" -ne 'TestWithoutNotifications') { "$($Write.Cmdlet) may only create a policy in simulation"; continue }
            if ($Key -eq 'Workload' -and "$Value" -notin @('Exchange', 'SharePoint', 'OneDriveForBusiness')) { "$($Write.Cmdlet) has the unknown workload $Value"; continue }
            if ($Key -in @('OverwriteLabel', 'Disabled') -and $Value -isnot [bool]) { "$($Write.Cmdlet) needs $Key as true or false"; continue }
            if ($Key -eq 'StartSimulation' -and $Value -ne $true) { "$($Write.Cmdlet) needs StartSimulation as true"; continue }
            if ($Key -eq 'AdvancedRule' -and ($Value -isnot [string] -or -not $Value.TrimStart().StartsWith('{'))) { "$($Write.Cmdlet) needs AdvancedRule as JSON text"; continue }
        }
        if ($Write.Cmdlet -like 'Set-*' -and $Write.Params.Count -lt 2) { "$($Write.Cmdlet) changes nothing" }
    }
    if ($Refused) { throw [System.ArgumentException]::new("Nothing was written to auto-labeling policy '$Name': $(@($Refused)[0]).") }

    $Done = [System.Collections.Generic.List[string]]::new()
    $Failure = $null
    foreach ($Write in $Comparison.Writes) {
        $Params = @{}
        foreach ($Key in $Write.Params.Keys) { $Params[$Key] = $Write.Params[$Key] }
        try {
            $null = New-ExoRequest -tenantid $TenantFilter -cmdlet $Write.Cmdlet -cmdParams $Params -Compliance -useSystemMailbox $true -SkipTextReplacement -ErrorAction Stop
        } catch {
            $ErrorMessage = Get-CippException -Exception $_
            $Reason = "$($ErrorMessage.NormalizedError)".TrimEnd('.', ' ')
            if ($Reason -match "Could not find rule pack associated with sensitive information type '([^']+)'") {
                $Reason = "this tenant has no sensitive information type named '$($Matches[1])'; create it first"
            }
            $Failure = if ($Done.Count -gt 0) {
                "$($Done -join ', '), then $($Write.Doing) failed in ${TenantFilter}: $Reason. $(if ($Write.Params.StartSimulation) { 'Once that is fixed, use Start simulation on the Auto-labeling Policies page.' } else { 'Deploy again once that is fixed: a deploy adds what is missing.' })"
            } else {
                "Nothing was written to auto-labeling policy '$Name' in ${TenantFilter}: $($Write.Doing) failed: $Reason."
            }
            $Failure = $Failure.Substring(0, 1).ToUpperInvariant() + $Failure.Substring(1)
            Write-LogMessage -headers $Headers -API $APIName -tenant $TenantFilter -message $Failure -sev Error -LogData $ErrorMessage
            break
        }
        Write-LogMessage -headers $Headers -API $APIName -tenant $TenantFilter -message "Auto-labeling policy '$Name': $($Write.Summary)." -sev Info
        $Done.Add($Write.Summary)
    }

    [pscustomobject]@{ Done = @($Done); Failure = $Failure }
}
