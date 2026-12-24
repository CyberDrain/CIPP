function New-CIPPAudienceGroup {
    <#
    .SYNOPSIS
        Creates an audience's group in a tenant and records it, or returns the group another run already made for it.
    .DESCRIPTION
        The audience's AudienceTargets row is claimed (insert only) before the group is created, so the audience's own
        baseline run and a CA policy or enrollment restriction creating its missing groups at the same time never make
        two groups. The run that loses the claim uses the recorded group id, or throws when the group is still being
        created; a claim that still has no group after 10 minutes is abandoned and taken over. -Replace is the recorded
        group id the caller found deleted: that row is released first so the group can be created again.

        The group follows the audience: its name and description, security or mail-enabled security, role-assignable.
        Returns @{ GroupId; Created }.
    .FUNCTIONALITY
        Internal
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)]
        [string]$TenantFilter,
        # The audience template: GUID, name, description, groupType, roleAssignable
        [Parameter(Mandatory = $true)]
        $Audience,
        [string]$Replace
    )
    $AudienceId = "$($Audience.GUID)"
    $Name = "$($Audience.name)".Trim()
    $Mail = "$($Audience.groupType)" -eq 'mailEnabledSecurity'
    $Table = Get-CippTable -tablename 'AudienceTargets'
    $Claim = @{
        PartitionKey = (Get-CIPPTenantPartitionKey -TenantFilter $TenantFilter).Primary
        RowKey       = $AudienceId
        GroupId      = ''
        Kind         = $Mail ? 'mailEnabledSecurity' : 'security'
    }

    $Row = @(Get-CIPPAudienceTarget -TenantFilter $TenantFilter -AudienceId $AudienceId)[0]
    if ($Row -and $Row.GroupId -and "$($Row.GroupId)" -ne $Replace) { return @{ GroupId = "$($Row.GroupId)"; Created = $false } }
    if ($Row -and ($Row.GroupId -or ([datetimeoffset]$Row.Timestamp) -lt [datetimeoffset]::UtcNow.AddMinutes(-10))) {
        Remove-AzDataTableEntity @Table -Entity $Row -Force
    } elseif ($Row) {
        throw "The group of audience '$Name' is being created by another run; it is used on the next run."
    }
    try {
        Add-CIPPAzDataTableEntity @Table -Entity $Claim
    } catch {
        $Row = @(Get-CIPPAudienceTarget -TenantFilter $TenantFilter -AudienceId $AudienceId)[0]
        if (-not $Row) { throw }
        if ($Row.GroupId) { return @{ GroupId = "$($Row.GroupId)"; Created = $false } }
        throw "The group of audience '$Name' is being created by another run; it is used on the next run."
    }

    try {
        if ($Mail -and -not (Test-CIPPStandardLicense -StandardName 'AudienceTemplate' -TenantFilter $TenantFilter -Preset Exchange -SkipLog)) {
            throw "Audience '$Name': a mail-enabled security group needs Exchange Online, and the tenant is not licensed for it."
        }
        $Alias = ($Name -replace '[^a-zA-Z0-9_-]', '')
        $Alias = $Alias.Substring(0, [Math]::Min(64, $Alias.Length))
        $Description = "$($Audience.description)"
        if ($Mail) {
            # Exchange's Name is unique and at most 64 characters; DisplayName carries the audience's name. Without an
            # ASCII alias Exchange generates one.
            $ExoName = $Name.Substring(0, [Math]::Min(64, $Name.Length))
            $Params = @{ Name = $ExoName; DisplayName = $Name; Type = 'Security' }
            if ($Alias) { $Params.Alias = $Alias }
            if ($Description) { $Params.Description = $Description }
            $Created = New-ExoRequest -tenantid $TenantFilter -cmdlet 'New-DistributionGroup' -cmdParams $Params
            $GroupId = "$($Created.ExternalDirectoryObjectId)"
            if (-not $GroupId) { $GroupId = "$((New-ExoRequest -tenantid $TenantFilter -cmdlet 'Get-DistributionGroup' -cmdParams @{ Identity = $ExoName }).ExternalDirectoryObjectId)" }
        } else {
            $Body = [ordered]@{ displayName = $Name; mailEnabled = $false; securityEnabled = $true; mailNickname = ($Alias ? $Alias : 'audience') }
            if ($Audience.roleAssignable -eq $true) { $Body.isAssignableToRole = $true }
            if ($Description) { $Body.description = $Description }
            $GroupId = "$((New-GraphPOSTRequest -uri 'https://graph.microsoft.com/v1.0/groups' -tenantid $TenantFilter -type POST -body ([CIPP.CippJson]::ToJson($Body, 5))).id)"
        }
        if (-not $GroupId) { throw "Audience '$Name': the group was not created." }
    } catch {
        Remove-AzDataTableEntity @Table -Entity $Claim -Force
        throw
    }
    $Record = $Claim.Clone()
    $Record.GroupId = $GroupId
    Add-CIPPAzDataTableEntity @Table -Force -Entity $Record
    Write-LogMessage -API 'Audiences' -tenant $TenantFilter -message "Created group '$Name' ($GroupId) for audience '$Name'." -Sev 'Info'
    @{ GroupId = $GroupId; Created = $true }
}
