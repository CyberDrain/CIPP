function Set-CIPPSensitivityLabelPolicy {
    <#
    .SYNOPSIS
        Sends the one write that Compare-CIPPSensitivityLabelPolicy worked out for a sensitivity label policy.
    .DESCRIPTION
        Never reads from Microsoft. Sends New-LabelPolicy or Set-LabelPolicy once, logs the change and returns its summary. An update only adds labels and sets settings: it never removes a label, clears a setting or changes who the policy publishes to. On failure it logs the error and throws.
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

    $Write = $Comparison.Write
    $Allowed = if ($Write.Cmdlet -eq 'Set-LabelPolicy') { @('Identity', 'AddLabels', 'AdvancedSettings') } elseif ($Write.Cmdlet -eq 'New-LabelPolicy') { @('Name', 'Labels', 'ExchangeLocation', 'Comment', 'AdvancedSettings') }
    $Refused = if (-not $Allowed) { 'there is no write to send' } else {
        foreach ($Key in $Write.Params.Keys) {
            if ($Key -notin $Allowed -or ($Key -eq 'ExchangeLocation' -and $Write.Params[$Key] -ne 'All')) { "$($Write.Cmdlet) may not carry $Key $($Write.Params[$Key])" }
        }
        if ($Write.Params['AdvancedSettings']) {
            foreach ($Setting in $Write.Params['AdvancedSettings'].GetEnumerator()) { if ([string]::IsNullOrWhiteSpace("$($Setting.Value)")) { "the setting $($Setting.Key) has no value" } }
        }
    }
    if ($Refused) { throw [System.ArgumentException]::new("Nothing was written to label policy '$($Comparison.Name)': $(@($Refused)[0]).") }

    $Params = @{}
    foreach ($Key in $Write.Params.Keys) { $Params[$Key] = $Write.Params[$Key] }
    if ($Params.ContainsKey('AdvancedSettings')) { $Params['AdvancedSettings'] = ConvertTo-CIPPExoHashtable -InputObject $Write.Params['AdvancedSettings'] }
    try {
        $null = New-ExoRequest -tenantid $TenantFilter -cmdlet $Write.Cmdlet -cmdParams $Params -Compliance -useSystemMailbox $true -SkipTextReplacement -ErrorAction Stop
    } catch {
        $ErrorMessage = Get-CippException -Exception $_
        $Message = "Could not write label policy '$($Comparison.Name)' in $($TenantFilter): $($ErrorMessage.NormalizedError)"
        Write-LogMessage -headers $Headers -API $APIName -tenant $TenantFilter -message $Message -sev Error -LogData $ErrorMessage
        throw $Message
    }
    Write-LogMessage -headers $Headers -API $APIName -tenant $TenantFilter -message $Write.Summary -sev Info
    $Write.Summary
}
