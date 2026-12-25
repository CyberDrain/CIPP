function Invoke-CIPPBaselineMailContacts {
    <#
    .SYNOPSIS
        MailContacts executor: writes the configured organization contacts.
    .DESCRIPTION
        One app-only PATCH carrying only the members the baseline configures - the
        classic's write: marketing and technical addresses replace their lists, and the
        general contact and privacy statement URL land on the privacy profile together.
    .FUNCTIONALITY
        Internal
    #>
    [CmdletBinding()]
    param(
        $Remediate,
        $TenantFilter,
        $Current
    )

    $OrgId = "$($Current.organizationId)"
    if ([string]::IsNullOrWhiteSpace($OrgId)) { return }

    $Body = [PSCustomObject]@{}
    if (-not [string]::IsNullOrWhiteSpace("$($Remediate.marketingContact)")) {
        $Body | Add-Member -NotePropertyName 'marketingNotificationEmails' -NotePropertyValue @("$($Remediate.marketingContact)")
    }
    $TechSet = @(@("$($Remediate.securityContact)", "$($Remediate.techContact)") | Where-Object { -not [string]::IsNullOrWhiteSpace($_) } | Select-Object -Unique)
    if ($TechSet.Count -gt 0) {
        $Body | Add-Member -NotePropertyName 'technicalNotificationMails' -NotePropertyValue @($TechSet)
    }
    $Contact = "$($Remediate.generalContact)"
    $StatementUrl = "$($Remediate.privacyStatementUrl)"
    if ($Contact -or $StatementUrl) {
        # Graph replaces the whole privacyProfile and ignores a body holding a null, so the half
        # not configured is resent from the live value, or left out when it is empty.
        $Live = (New-GraphGetRequest -uri "https://graph.microsoft.com/v1.0/organization/$OrgId`?`$select=privacyProfile" -tenantid $TenantFilter -AsApp $true).privacyProfile
        $Privacy = @{}
        if (-not $Contact) { $Contact = "$($Live.contactEmail)" }
        if (-not $StatementUrl) { $StatementUrl = "$($Live.statementUrl)" }
        if ($Contact) { $Privacy['contactEmail'] = $Contact }
        if ($StatementUrl) { $Privacy['statementUrl'] = $StatementUrl }
        $Body | Add-Member -NotePropertyName 'privacyProfile' -NotePropertyValue $Privacy
    }
    if (@($Body.PSObject.Properties).Count -eq 0) { return }

    $null = New-GraphPostRequest -tenantid $TenantFilter -uri "https://graph.microsoft.com/v1.0/organization/$OrgId" -type PATCH -body (ConvertTo-Json -InputObject $Body -Depth 5) -AsApp $true -ContentType 'application/json'
    Write-LogMessage -API 'Baselines' -tenant $TenantFilter -message 'Updated the organization notification contacts.' -Sev 'Info'
}
