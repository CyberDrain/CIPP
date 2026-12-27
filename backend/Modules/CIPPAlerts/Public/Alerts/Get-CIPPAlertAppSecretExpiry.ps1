function Get-CIPPAlertAppSecretExpiry {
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
        Write-Information "Checking app expire for $($TenantFilter)"
        $appList = New-GraphGetRequest -uri "https://graph.microsoft.com/beta/applications?`$select=appId,displayName,passwordCredentials" -tenantid $TenantFilter
    } catch {
        $ErrorMessage = Get-CippException -Exception $_
        Write-LogMessage -API 'Alerts' -tenant $TenantFilter -message "Application secret expiry alert: unable to list applications: $($ErrorMessage.NormalizedError)" -sev Error -LogData $ErrorMessage
        return
    }

    $Excluded = @(([string](Get-CIPPTextReplacement -TenantFilter $TenantFilter -Text ([string]$InputValue))).Split(',').Trim().Where({ $_ }))
    $AlertData = [System.Collections.Generic.List[PSCustomObject]]::new()

    foreach ($App in $applist) {
        if ($App.displayName -match 'ConnectSyncProvisioning') { continue }
        if ($Excluded -contains $App.appId -or $Excluded -contains $App.displayName) { continue }
        Write-Information "checking $($App.displayName)"
        if ($App.passwordCredentials) {
            foreach ($Credential in $App.passwordCredentials) {
                if ($Credential.endDateTime -lt (Get-Date).AddDays(30) -and $Credential.endDateTime -gt (Get-Date).AddDays(-7)) {
                    Write-Information ("Application '{0}' has secrets expiring on {1}" -f $App.displayName, $Credential.endDateTime)

                    $Message = [PSCustomObject]@{
                        Id         = '{0}-{1}' -f $App.appId, $Credential.keyId
                        AppName    = $App.displayName
                        AppId      = $App.appId
                        Expires    = $Credential.endDateTime
                        SecretName = $Credential.displayName
                        SecretID   = $Credential.keyId
                        Tenant     = $TenantFilter
                    }
                    $AlertData.Add($Message)
                }
            }
        }
    }
    Write-AlertTrace -cmdletName $MyInvocation.MyCommand -tenantFilter $TenantFilter -data $AlertData
}
