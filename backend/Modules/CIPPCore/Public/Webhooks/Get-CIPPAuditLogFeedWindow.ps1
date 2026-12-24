function Get-CIPPAuditLogFeedWindow {
    <#
    .SYNOPSIS
        The range of a feed one round reads, on whole minutes: from the pinned start to the last whole minute, at most 2
        hours, never more than 7 days back.
    .DESCRIPTION
        Both ends are whole UTC minutes, so the same range asked for twice is the same query and Microsoft answers it
        with the same content ids. The start is the cursor's ListFromUtc, which stays where it is between rounds and moves
        only in Push-AuditLogFeedCursorV3, so content that is published late is listed again until the start passes it.
        A cursor without ListFromUtc (a new one, or one written before) starts at its ListedThroughUtc or LastEndUtc, or an
        hour back. A start further back than MaxAgeHours is cut to it and Skipped says from where, so the caller can say
        what was not read. Returns $null when there is nothing to read yet.
    .FUNCTIONALITY
        Internal
    #>
    [CmdletBinding()]
    # The 7 days Microsoft keeps content, less a minute so the first listing is not refused for starting too far back.
    param($ListFromUtc, $ListedThroughUtc, $LastEndUtc, [int]$MaxAgeHours = 167, [datetime]$Now = [datetime]::UtcNow)

    $Now = $Now.ToUniversalTime()
    $End = [datetime]::new($Now.Year, $Now.Month, $Now.Day, $Now.Hour, $Now.Minute, 0, [System.DateTimeKind]::Utc)
    $Floor = $End.AddHours(-$MaxAgeHours)
    $From = $ListFromUtc ?? $ListedThroughUtc ?? $LastEndUtc
    $Start = if ($From) {
        $Value = ([datetimeoffset]$From).UtcDateTime
        [datetime]::new($Value.Year, $Value.Month, $Value.Day, $Value.Hour, $Value.Minute, 0, [System.DateTimeKind]::Utc)
    } else { $End.AddHours(-1) }
    $Skipped = $null
    if ($Start -lt $Floor) { $Skipped = $Start; $Start = $Floor }
    $Stop = if ($Start.AddHours(2) -lt $End) { $Start.AddHours(2) } else { $End }
    if ($Start -ge $Stop) { return $null }
    [pscustomobject]@{ Start = $Start; End = $Stop; Skipped = $Skipped }
}
