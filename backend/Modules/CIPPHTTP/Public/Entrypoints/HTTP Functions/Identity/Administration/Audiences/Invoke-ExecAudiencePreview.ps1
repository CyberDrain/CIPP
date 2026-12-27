function Invoke-ExecAudiencePreview {
    <#
    .FUNCTIONALITY
        Entrypoint
    .ROLE
        Identity.User.Read
    .DESCRIPTION
        Evaluates an audience against one tenant's cached data without changing anything: a saved audience by audienceId, or an unsaved rule. For each member type the rules cover (users, devices, groups): how many match out of how many, how many meet each top-level condition, and up to 2,000 of them (members first) with the top-level conditions each does not meet. With rules and the audienceId of a saved audience, also each object's state under the saved rules, changes first, and how many join and leave; a section the rules no longer have reports the members it would remove. Always-included users count as members, and the owners section shows who would own the group. Tenant variables are filled in for the tenant.
    #>
    [CmdletBinding()]
    param($Request, $TriggerMetadata)
    $TenantFilter = $Request.Body.tenantFilter
    # The GUID of a saved audience to preview
    $AudienceId = "$($Request.Body.audienceId)"
    # Unsaved rules to preview instead of a saved audience: { users; devices; groups }, each { match; conditions }
    $Rules = $Request.Body.rules
    # With rules: users added whatever the rules say (UPNs or display names)
    $AlwaysInclude = $Request.Body.alwaysInclude
    # With rules: the group's owners by name, and a users rule for more owners
    $OwnerList = $Request.Body.ownerList
    $OwnerRules = $Request.Body.ownerRules
    if (-not $TenantFilter) {
        return ([HttpResponseContext]@{ StatusCode = [HttpStatusCode]::BadRequest; Body = @{ Results = 'Choose a tenant to preview the audience in.' } })
    }
    if ($TenantFilter -eq 'AllTenants' -or "$TenantFilter".StartsWith('group:')) {
        return ([HttpResponseContext]@{ StatusCode = [HttpStatusCode]::BadRequest; Body = @{ Results = 'Choose a single tenant to preview the audience in.' } })
    }
    if (-not $Rules -and -not $AudienceId) {
        return ([HttpResponseContext]@{ StatusCode = [HttpStatusCode]::BadRequest; Body = @{ Results = 'Send an audienceId or rules to preview.' } })
    }

    try {
        # Tenant variables (%variable%) are filled in, in the rules and in every audience they can reach.
        $Audiences = Get-CIPPAudienceTemplate -TenantFilter $TenantFilter
        # Edited rules for a saved audience are compared with what its saved rules match, so changes show by member.
        $Saved = $null
        if (-not $Rules) {
            if (-not $Audiences.ContainsKey($AudienceId)) { throw [System.Management.Automation.ItemNotFoundException]::new("Audience $AudienceId does not exist.") }
            $Draft = $Audiences[$AudienceId]
        } else {
            if ($AudienceId -and $Audiences.ContainsKey($AudienceId)) { $Saved = $Audiences[$AudienceId] }
            $Draft = @{
                rules         = $Rules
                alwaysInclude = @(foreach ($Pin in @($AlwaysInclude)) { "$($Pin.value ?? $Pin)" })
                ownerList     = @(foreach ($Pin in @($OwnerList)) { "$($Pin.value ?? $Pin)" })
                ownerRules    = $OwnerRules
            }
            $Json = [CIPP.CippJson]::ToJson($Draft, 30) ?? (ConvertTo-Json -InputObject $Draft -Depth 30 -Compress)
            $Draft = [CIPP.CippJson]::ConvertFromJson((Get-CIPPTextReplacement -TenantFilter $TenantFilter -Text $Json -EscapeForJson), $null)
        }
        $Sections = [ordered]@{}
        foreach ($Key in 'users', 'devices', 'groups', 'owners') {
            $ObjectType = $Key -eq 'owners' ? 'users' : $Key
            $Rule = $Key -eq 'owners' ? $Draft.ownerRules : $Draft.rules.$Key
            $Pins = [string[]]@(@(switch ($Key) { 'owners' { $Draft.ownerList } 'users' { $Draft.alwaysInclude } }).Where({ "$_".Trim() }))
            $Before = $null
            if ($null -ne $Saved) {
                $Before = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
                $SavedRule = $Key -eq 'owners' ? $Saved.ownerRules : $Saved.rules.$Key
                $SavedPins = [string[]]@(@(switch ($Key) { 'owners' { $Saved.ownerList } 'users' { $Saved.alwaysInclude } }).Where({ "$_".Trim() }))
                if ($null -ne $SavedRule -or $SavedPins.Count -gt 0) { $Before.UnionWith([string[]]@((Invoke-CIPPAudienceEvaluation -TenantFilter $TenantFilter -Rule $SavedRule -AlwaysInclude $SavedPins -Audiences $Audiences -AudienceId $AudienceId -ObjectType $ObjectType).MemberIds)) }
            }
            if ($null -eq $Rule -and $Pins.Count -eq 0) {
                # A section turned off while editing: every member it matched would leave (owners are kept).
                if ($Key -ne 'owners' -and $null -ne $Before -and $Before.Count -gt 0) { $Sections[$Key] = [ordered]@{ Removed = $true; Count = 0; BeforeCount = $Before.Count; Leaving = $Before.Count } }
                continue
            }
            $Evaluation = Invoke-CIPPAudienceEvaluation -TenantFilter $TenantFilter -Rule $Rule -AlwaysInclude $Pins -Audiences $Audiences -AudienceId $AudienceId -ObjectType $ObjectType -Breakdown -Before $Before
            $Sections[$Key] = [ordered]@{ Count = $Evaluation.Count; Total = $Evaluation.Total; ConditionCounts = $Evaluation.ConditionCounts; Objects = $Evaluation.Objects }
            if ($null -ne $Before) { foreach ($Field in 'BeforeCount', 'Joining', 'Leaving') { $Sections[$Key][$Field] = $Evaluation.$Field } }
        }
        if (@($Sections.Keys).Where({ $_ -ne 'owners' }).Count -eq 0) { throw [System.ArgumentException]::new('The audience has no rules for users, devices or groups.') }
        $Body = @{
            Results  = (@(foreach ($Type in $Sections.Keys) {
                        $Section = $Sections[$Type]
                        $Cap = if ($Type -eq 'owners' -and $Section.Count -gt 100) { ' (the first 100 become owners)' }
                        if ($Section.Contains('BeforeCount')) { "$Type $($Section.BeforeCount) -> $($Section.Count) (+$($Section.Joining ?? 0) -$($Section.Leaving))$Cap" }
                        else { "$($Section.Count) of $($Section.Total) $Type$Cap" }
                    }) -join ', ') + ($Saved ? '.' : ' match.')
            Sections = $Sections
        }
        $StatusCode = [HttpStatusCode]::OK
    } catch {
        $ErrorMessage = Get-CippException -Exception $_
        $StatusCode = Get-CippErrorStatusCode -ErrorRecord $_
        $Body = @{ Results = "Could not preview the audience: $($ErrorMessage.NormalizedError)" }
        if ([int]$StatusCode -ge 500) {
            Write-LogMessage -headers $Request.Headers -API $Request.Params.CIPPEndpoint -tenant $TenantFilter -message $Body.Results -Sev 'Error' -LogData $ErrorMessage
        }
    }

    return ([HttpResponseContext]@{
            StatusCode = $StatusCode
            Body       = $Body
        })
}
