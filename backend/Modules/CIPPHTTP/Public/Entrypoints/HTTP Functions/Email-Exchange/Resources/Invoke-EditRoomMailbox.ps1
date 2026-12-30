Function Invoke-EditRoomMailbox {
    <#
    .FUNCTIONALITY
        Entrypoint
    .ROLE
        Exchange.Room.ReadWrite
    #>
    [CmdletBinding()]
    param($Request, $TriggerMetadata)

    $APIName = $Request.Params.CIPPEndpoint
    $Tenant = $Request.Body.tenantID


    $Results = [System.Collections.Generic.List[Object]]::new()
    $MailboxObject = $Request.Body
    $DefaultCalendarPermission = $MailboxObject.DefaultCalendarPermission.value ?? $MailboxObject.DefaultCalendarPermission

    # First update the mailbox properties
    $UpdateMailboxParams = @{
        Identity    = $MailboxObject.roomId
        DisplayName = $MailboxObject.displayName
    }

    if (![string]::IsNullOrWhiteSpace($MailboxObject.capacity)) {
        $UpdateMailboxParams.Add('ResourceCapacity', $MailboxObject.capacity)
    }
    if (![string]::IsNullOrWhiteSpace($MailboxObject.hiddenFromAddressListsEnabled)) {
        $UpdateMailboxParams.Add('HiddenFromAddressListsEnabled', $MailboxObject.hiddenFromAddressListsEnabled)
    }


    # Then update the place properties
    $UpdatePlaceParams = @{
        Identity = $MailboxObject.roomId
    }

    # Add optional parameters if they exist
    $PlaceProperties = @(
        'Building', 'Floor', 'FloorLabel', 'Phone',
        'AudioDeviceName', 'VideoDeviceName', 'DisplayDeviceName',
        'IsWheelChairAccessible', 'Tags',
        'Street', 'City', 'State', 'CountryOrRegion', 'Desks',
        'PostalCode', 'Localities', 'SpaceType', 'CustomSpaceType',
        'ResourceLinks'
    )

    foreach ($prop in $PlaceProperties) {
        if (![string]::IsNullOrWhiteSpace($MailboxObject.$prop)) {
            $UpdatePlaceParams[$prop] = $MailboxObject.$prop
        }
    }


    # Then update the calendar properties
    $UpdateCalendarParams = @{
        Identity = $MailboxObject.roomId
    }

    $CalendarProperties = @(
        'AllowConflicts', 'AllowRecurringMeetings', 'BookingWindowInDays',
        'MaximumDurationInMinutes', 'ProcessExternalMeetingMessages', 'EnforceCapacity',
        'ForwardRequestsToDelegates', 'ScheduleOnlyDuringWorkHours', 'AutomateProcessing',
        'AddOrganizerToSubject', 'DeleteComments', 'DeleteSubject', 'RemovePrivateProperty',
        'RemoveCanceledMeetings', 'RemoveOldMeetingMessages'
    )

    foreach ($prop in $CalendarProperties) {
        if (![string]::IsNullOrWhiteSpace($MailboxObject.$prop)) {
            $UpdateCalendarParams[$prop] = $MailboxObject.$prop
        }
    }

    # Then update the calendar configuration
    $UpdateCalendarConfigParams = @{
        Identity = $MailboxObject.roomId
    }

    # Exchange parameter name = request field name
    $CalendarConfiguration = @{
        WorkDays              = 'WorkDays'
        WorkingHoursStartTime = 'WorkHoursStartTime'
        WorkingHoursEndTime   = 'WorkHoursEndTime'
        WorkingHoursTimeZone  = 'WorkingHoursTimeZone'
    }

    foreach ($Param in $CalendarConfiguration.Keys) {
        $Value = $MailboxObject.($CalendarConfiguration[$Param])
        if (![string]::IsNullOrWhiteSpace($Value)) {
            $UpdateCalendarConfigParams[$Param] = $Value
        }
    }

    $Failed = 0
    $Updated = [System.Collections.Generic.List[string]]::new()
    $Step = 'Mailbox, Place & Calendar Properties'

    try {
        # Batch mailbox, place, and calendar processing together
        $Updates = [ordered]@{
            'Set-Mailbox'            = @{ Part = 'Mailbox Properties'; Parameters = $UpdateMailboxParams }
            'Set-Place'              = @{ Part = 'Place Properties'; Parameters = $UpdatePlaceParams }
            'Set-CalendarProcessing' = @{ Part = 'Calendar Properties'; Parameters = $UpdateCalendarParams }
        }
        # Exchange can refuse Set-Place for CIPP, so only send it when there is something to change
        if ($UpdatePlaceParams.Count -eq 1) { $Updates.Remove('Set-Place') }
        # A command with an OperationGuid always gets an answer, so a missing one counts as a failure
        $BulkBatch = foreach ($Cmdlet in $Updates.Keys) {
            @{ CmdletInput = @{ CmdletName = $Cmdlet; Parameters = $Updates[$Cmdlet].Parameters }; OperationGuid = [guid]::NewGuid().ToString() }
        }
        $BulkResults = New-ExoBulkRequest -tenantid $Tenant -cmdletArray $BulkBatch -ReturnWithCommand $true

        foreach ($Cmdlet in $Updates.Keys) {
            $Part = $Updates[$Cmdlet].Part
            $Answer = $BulkResults[$Cmdlet] | Select-Object -First 1
            if ($Answer -and -not $Answer.error) {
                $Updated.Add($Part)
                $Results.Add("Successfully updated room: $($MailboxObject.DisplayName) ($Part)")
            } else {
                $Failed++
                $ErrorText = if ($Answer) { Get-NormalizedError -Message $Answer.error } else { 'Exchange did not answer the request.' }
                $Message = "Failed to update room: $($MailboxObject.DisplayName) ($Part). $ErrorText"
                Write-LogMessage -headers $Request.Headers -API $APIName -tenant $Tenant -message $Message -Sev 'Error'
                $Results.Add($Message)
            }
        }

        $Step = 'Calendar Configuration'
        # Set-MailboxCalendarConfiguration requires anchor to the room mailbox
        $null = New-ExoRequest -tenantid $Tenant -cmdlet 'Set-MailboxCalendarConfiguration' -cmdParams $UpdateCalendarConfigParams -Anchor $MailboxObject.roomId
        $Updated.Add($Step)
        $Results.Add("Successfully updated room: $($MailboxObject.DisplayName) ($Step)")

        if (![string]::IsNullOrWhiteSpace($DefaultCalendarPermission)) {
            $Step = 'Default Calendar Permission'
            $CalendarFolder = New-ExoRequest -tenantid $Tenant -cmdlet 'Get-MailboxFolderStatistics' -cmdParams @{
                Identity    = $MailboxObject.roomId
                FolderScope = 'Calendar'
            } -Anchor $MailboxObject.roomId | Where-Object { $_.FolderType -eq 'Calendar' } | Select-Object -First 1 -ExcludeProperty *@odata.type*

            $CalendarFolderIdentity = if ($CalendarFolder -and $CalendarFolder.FolderId) {
                "$($MailboxObject.roomId):$($CalendarFolder.FolderId)"
            } elseif ($CalendarFolder -and $CalendarFolder.Name) {
                "$($MailboxObject.roomId):\$($CalendarFolder.Name)"
            } else {
                "$($MailboxObject.roomId):\Calendar"
            }

            $null = New-ExoRequest -tenantid $Tenant -cmdlet 'Set-MailboxFolderPermission' -cmdParams @{
                Identity     = $CalendarFolderIdentity
                User         = 'Default'
                AccessRights = $DefaultCalendarPermission
            } -Anchor $MailboxObject.roomId

            Sync-CIPPCalendarPermissionCache -TenantFilter $Tenant -MailboxIdentity $MailboxObject.roomId -FolderName 'Calendar' -User 'Default' -Permissions $DefaultCalendarPermission -Action 'Add'
            $Updated.Add($Step)
            $Results.Add("Successfully updated room: $($MailboxObject.DisplayName) ($Step)")
        }
    } catch {
        $Failed++
        $ErrorMessage = Get-CippException -Exception $_
        Write-LogMessage -headers $Request.Headers -API $APIName -tenant $Tenant -message "Failed to update room: $($MailboxObject.DisplayName) ($Step). Error: $($ErrorMessage.NormalizedError)" -Sev 'Error' -LogData $ErrorMessage
        $Results.Add("Failed to update room: $($MailboxObject.DisplayName) ($Step). $($ErrorMessage.NormalizedError)")
    }

    if ($Updated.Count -gt 0) {
        Write-LogMessage -headers $Request.Headers -API $APIName -tenant $Tenant -message "Updated room $($MailboxObject.DisplayName) ($($Updated -join ', '))" -Sev 'Info'
    }
    $StatusCode = Get-CippBulkStatusCode -Total $Results.Count -Failed $Failed

    $Body = [pscustomobject]@{ 'Results' = @($Results) }

    return ([HttpResponseContext]@{
            StatusCode = $StatusCode
            Body       = $Body
        })
}
