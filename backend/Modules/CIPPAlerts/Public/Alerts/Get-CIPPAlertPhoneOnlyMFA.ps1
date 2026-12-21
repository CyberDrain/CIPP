function Get-CIPPAlertPhoneOnlyMFA {
    <#
    .FUNCTIONALITY
        Entrypoint
    #>
    [CmdletBinding()]
    param (
        [Parameter(Mandatory = $false)]
        [Alias('input')]
        $InputValue,
        $TenantFilter
    )
    try {
        $IncludePhonePreferred = $InputValue -eq $true -or $InputValue.IncludePhonePreferred -eq $true
        $MFAReport = Get-CIPPMFAStateReport -TenantFilter $TenantFilter

        $Admins = [System.Collections.Generic.List[object]]::new()
        $Others = [System.Collections.Generic.List[object]]::new()
        foreach ($Row in $MFAReport) {
            if ($Row.AccountEnabled -ne $true -or $Row.UserType -eq 'Guest') { continue }
            if ($Row.SmsVoiceProvider -in @('Live', 'SMS and voice off')) { continue }
            if ($Row.PhoneMFA -ne 'Phone only' -and -not ($IncludePhonePreferred -and $Row.PhoneMFA -eq 'Phone preferred')) { continue }
            $Item = [PSCustomObject]@{
                UserPrincipalName = $Row.UPN
                DisplayName       = $Row.DisplayName
                IsAdmin           = [bool]$Row.IsAdmin
                PhoneMFA          = $Row.PhoneMFA
                DefaultMethod     = $Row.DefaultMethod
                SmsVoiceProvider  = $Row.SmsVoiceProvider
                Tenant            = $TenantFilter
            }
            if ($Item.IsAdmin) { $Admins.Add($Item) } else { $Others.Add($Item) }
        }
        $Admins.AddRange($Others)

        Write-AlertTrace -cmdletName $MyInvocation.MyCommand -tenantFilter $TenantFilter -data $Admins
    } catch {
        $ErrorMessage = Get-CippException -Exception $_
        Write-LogMessage -API 'Alerts' -tenant $TenantFilter -message "Failed to check SMS and voice MFA reliance for $($TenantFilter): $($ErrorMessage.NormalizedError)" -sev Error -LogData $ErrorMessage
    }
}
