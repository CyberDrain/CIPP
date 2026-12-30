function Protect-CIPPResultPassword {
    <#
    .SYNOPSIS
        Removes passwords from task results before they are saved or sent.
    .DESCRIPTION
        A result carries a password as its copyField, or as the Password of a result envelope. Saved copies
        never keep it. A notification keeps it only where the password settings allow, and with -LinksOnly
        only when it is a Password Push link.
    .FUNCTIONALITY
        Internal
    #>
    [CmdletBinding()]
    param(
        $Results,
        [string]$Text,
        [bool]$Allow = $false,
        [bool]$LinksOnly = $false
    )
    if (-not $Text -or ($Allow -and -not $LinksOnly)) { return $Text }
    foreach ($Item in @($Results)) {
        if ($null -eq $Item -or $Item -is [string]) { continue }
        $Secrets = @($Item.copyField; $Item.Password; foreach ($Row in @($Item.Results)) { if ($Row -isnot [string]) { $Row.copyField } })
        foreach ($Secret in $Secrets) {
            if ($Secret -isnot [string] -or $Secret.Length -lt 4) { continue }
            if ($Allow -and $Secret -match '^https?://') { continue }
            # The value as written, inside serialised JSON, and inside HTML.
            foreach ($Form in @($Secret, (ConvertTo-Json -InputObject $Secret -Compress).Trim('"'), [System.Web.HttpUtility]::HtmlEncode($Secret))) {
                $Text = $Text.Replace($Form, '(hidden)')
            }
        }
    }
    return $Text
}
