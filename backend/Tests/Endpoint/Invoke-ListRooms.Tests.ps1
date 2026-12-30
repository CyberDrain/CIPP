# An Exchange error record has none of the room fields, so it would come out as one blank room.

BeforeAll {
    $RepoRoot = Split-Path -Parent (Split-Path -Parent (Split-Path -Parent $PSCommandPath))
    . (Join-Path $RepoRoot 'Modules/CIPPHTTP/Public/Entrypoints/HTTP Functions/Email-Exchange/Resources/Invoke-ListRooms.ps1')

    class HttpResponseContext {
        [object]$StatusCode
        [object]$Body
    }
    if (-not ('HttpStatusCode' -as [type])) {
        [psobject].Assembly.GetType('System.Management.Automation.TypeAccelerators')::Add('HttpStatusCode', [System.Net.HttpStatusCode])
    }
    function New-ExoBulkRequest { param($tenantid, $cmdletArray, $ReturnWithCommand) }
    function New-ExoRequest { param($tenantid, $cmdlet, $cmdParams, $Anchor, $UseSystemMailbox) }
    function Get-NormalizedError { param($Message) $Message }
}

Describe 'Invoke-ListRooms' {
    It 'returns the Exchange error with a 500 when the rooms cannot be read (<Name>)' -ForEach @(
        @{ Name = 'list'; RoomId = $null }
        @{ Name = 'one room'; RoomId = 'room1' }
    ) {
        Mock New-ExoBulkRequest { $Out = @{}; foreach ($Cmd in $cmdletArray) { $Out[$Cmd.CmdletInput.CmdletName] = @([pscustomobject]@{ error = 'Exchange batch request failed (HTTP 401)'; target = $null }) }; $Out }
        Mock New-ExoRequest { [pscustomobject]@{ WorkDays = 'Weekdays' } }
        $Response = Invoke-ListRooms -Request @{ Query = @{ tenantFilter = 'contoso.com'; roomId = $RoomId } }
        [int]$Response.StatusCode | Should -Be 500
        $Response.Body | Should -Be 'Exchange batch request failed (HTTP 401)'
    }

    It 'lists the rooms, also when their places cannot be read' {
        Mock New-ExoBulkRequest { @{ 'Get-Mailbox' = @(foreach ($i in 1, 2) { [pscustomobject]@{ DisplayName = "Room $i"; UserPrincipalName = "room$i@contoso.com"; PrimarySmtpAddress = "room$i@contoso.com" } }); 'Get-Place' = @([pscustomobject]@{ error = 'nope'; target = $null }) } }
        $Response = Invoke-ListRooms -Request @{ Query = @{ tenantFilter = 'contoso.com' } }
        [int]$Response.StatusCode | Should -Be 200
        $Response.Body.displayName | Should -Be @('Room 1', 'Room 2')
    }
}
