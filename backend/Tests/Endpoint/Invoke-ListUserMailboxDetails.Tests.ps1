# Pester tests for Invoke-ListUserMailboxDetails: forwarding, regional settings and archive statistics.

BeforeAll {
    $RepoRoot = Split-Path -Parent (Split-Path -Parent (Split-Path -Parent $PSCommandPath))

    class HttpResponseContext {
        [int]$StatusCode
        [object]$Body
    }

    function Get-CIPPTable { param($TableName) }
    function Get-CIPPAzDataTableEntity { param($Context, $Filter) }
    function ConvertTo-CIPPODataFilterValue { param($Value) $Value }
    function New-GraphGetRequest { param($uri, $tenantid, $scope, $noPagination, $AsApp, $extraHeaders) }
    function New-GraphPOSTRequest { param($uri, $tenantid, $body) }
    function New-ExoBulkRequest { param($TenantId, $CmdletArray, $returnWithCommand, [int]$BatchSize, [int]$MaxConcurrency) }
    function New-ExoRequest { param($tenantid, $cmdlet, $cmdParams, $Select) }
    function Get-CIPPAutoExpandingArchiveState { param($MailboxAutoExpandingArchiveEnabled, $OrgAutoExpandingArchiveEnabled) }
    function Get-ExoOnlineStringBytes { param($SizeString) 0 }
    function Get-Tenants { param($TenantFilter) [pscustomobject]@{ customerId = 'tenant-guid' } }
    function New-CIPPDbRequest { param($TenantFilter, $Type, $Fields, $Id) }

    $EndpointPath = Join-Path $RepoRoot 'Modules/CIPPHTTP/Public/Entrypoints/HTTP Functions/Identity/Administration/Users/Invoke-ListUserMailboxDetails.ps1'
    $EndpointScript = [ScriptBlock]::Create("using namespace System.Net`n" + (Get-Content -LiteralPath $EndpointPath -Raw))
    . $EndpointScript

    function New-DetailsRequest {
        [pscustomobject]@{
            Params  = @{ CIPPEndpoint = 'ListUserMailboxDetails' }
            Headers = @{}
            Query   = [pscustomobject]@{ tenantFilter = 'contoso.com'; UserID = 'user-guid'; userMail = 'sseck@contoso.com' }
        }
    }

    function Set-Mailbox {
        param($ForwardingAddress, $ForwardingSmtpAddress)
        $script:Mailbox = [pscustomobject]@{
            ArchiveGuid           = '00000000-0000-0000-0000-000000000000'
            ForwardingAddress     = $ForwardingAddress
            ForwardingSmtpAddress = $ForwardingSmtpAddress
            EmailAddresses        = @('SMTP:sseck@contoso.com')
        }
    }
}

Describe 'Invoke-ListUserMailboxDetails - forwarding' {
    BeforeEach {
        Set-Mailbox
        # Exchange recipient names: a contact by display name, a user by alias, a group by alias_<id>
        $script:Recipients = @{
            'Ann Contact'                                 = [pscustomobject]@{ DisplayName = 'Ann Contact'; PrimarySmtpAddress = 'ann@gmail.com'; RecipientTypeDetails = 'MailContact'; ExternalDirectoryObjectId = 'contact-guid' }
            'boss'                                        = [pscustomobject]@{ DisplayName = 'The Boss'; PrimarySmtpAddress = 'boss@contoso.com'; RecipientTypeDetails = 'UserMailbox'; ExternalDirectoryObjectId = '11111111-1111-1111-1111-111111111111' }
            'Retail_4dc520f7-a756-4109-8a57-6d2cf06ea833' = [pscustomobject]@{ DisplayName = 'Retail'; PrimarySmtpAddress = 'retail@contoso.com'; RecipientTypeDetails = 'GroupMailbox'; ExternalDirectoryObjectId = '4dc520f7-a756-4109-8a57-6d2cf06ea833' }
            'ed_c5c0fe2d15'                               = [pscustomobject]@{ DisplayName = 'Ed'; PrimarySmtpAddress = 'ed@contoso.com'; RecipientTypeDetails = 'UserMailbox'; ExternalDirectoryObjectId = '55555555-5555-5555-5555-555555555555' }
        }
        Mock -CommandName New-ExoRequest -MockWith {
            $Found = $script:Recipients[$cmdParams.Identity]
            if (-not $Found) { throw "The operation couldn't be performed because object '$($cmdParams.Identity)' couldn't be found." }
            $Found
        } -ParameterFilter { $cmdlet -eq 'Get-Recipient' }
        Mock -CommandName Get-CIPPTable -MockWith { @{} }
        Mock -CommandName Get-CIPPAzDataTableEntity -MockWith { $null }
        Mock -CommandName New-CIPPDbRequest -MockWith { $null }
        Mock -CommandName Get-CIPPAutoExpandingArchiveState -MockWith { @{ AutoExpandingArchive = $false; AutoExpandingArchiveScope = $null } }
        Mock -CommandName New-ExoBulkRequest -MockWith { [pscustomobject]@{ 'Get-Mailbox' = $script:Mailbox } }
        Mock -CommandName New-GraphPOSTRequest -MockWith {
            $Ids = ($body | ConvertFrom-Json).ids
            [pscustomobject]@{ value = @(@(
                        [pscustomobject]@{ id = '11111111-1111-1111-1111-111111111111'; userPrincipalName = 'boss@contoso.com' }
                        [pscustomobject]@{ id = '22222222-2222-2222-2222-222222222222'; userPrincipalName = 'delegate@contoso.com' }
                    ).Where({ $_.id -in $Ids })) }
        } -ParameterFilter { $uri -like '*/directoryObjects/getByIds*' }
        Mock -CommandName New-GraphGetRequest -MockWith { [pscustomobject]@{ ItemCount = 0; TotalItemSize = '0 GB' } } -ParameterFilter { $uri -like '*GetMailboxStatistics*' }
    }

    It 'tells the mailbox actions whether the account is a priority account' {
        $script:Mailbox | Add-Member -NotePropertyName PersistedCapabilities -NotePropertyValue @('BPOS_S_Standard', 'CapabilityVIP')

        $Body = (Invoke-ListUserMailboxDetails -Request (New-DetailsRequest)).Body[0]

        $Body.MailboxActionsData.PriorityAccount | Should -BeTrue
    }

    It 'returns the contact with its object ID when the forward resolves to a contact' {
        Set-Mailbox -ForwardingAddress 'Ann Contact'

        $Body = (Invoke-ListUserMailboxDetails -Request (New-DetailsRequest)).Body[0]

        $Body.ForwardingAddress | Should -Be 'ann@gmail.com'
        $Body.ForwardingContact.id | Should -Be 'contact-guid'
        $Body.ForwardingContact.displayName | Should -Be 'Ann Contact'
        $Body.ForwardingContact.mail | Should -Be 'ann@gmail.com'
        @($Body.ForwardingContact.PSObject.Properties.Name) | Should -Be @('id', 'displayName', 'mail')
        Should -Invoke New-ExoRequest -Times 1 -Exactly -ParameterFilter { $cmdlet -eq 'Get-Recipient' -and $cmdParams.Identity -eq 'Ann Contact' }
    }

    It 'returns the address of a recipient whose Exchange name is neither its alias nor a user id' -ForEach @(
        @{ Name = 'Retail_4dc520f7-a756-4109-8a57-6d2cf06ea833'; Address = 'retail@contoso.com' }
        @{ Name = 'ed_c5c0fe2d15'; Address = 'ed@contoso.com' }
    ) {
        Set-Mailbox -ForwardingAddress $Name

        $Body = (Invoke-ListUserMailboxDetails -Request (New-DetailsRequest)).Body[0]

        $Body.ForwardingAddress | Should -Be $Address
        $Body.ForwardingContact | Should -BeNullOrEmpty
    }

    It 'sends every Exchange cmdlet in its own batch, all at once' {
        $null = Invoke-ListUserMailboxDetails -Request (New-DetailsRequest)

        Should -Invoke New-ExoBulkRequest -Times 1 -Exactly -ParameterFilter {
            $BatchSize -eq 1 -and @($CmdletArray).Count -gt 1 -and $MaxConcurrency -eq @($CmdletArray).Count
        }
    }

    It 'selects the mailbox by object id and only routes the statistics call by it' {
        $null = Invoke-ListUserMailboxDetails -Request (New-DetailsRequest)

        Should -Invoke New-ExoBulkRequest -Times 1 -Exactly -ParameterFilter {
            $Ids = @(@($CmdletArray).Where({ $_.CmdletInput.Parameters.Identity }).CmdletInput.Parameters.Identity)
            $Ids.Count -ge 6 -and @($Ids | Sort-Object -Unique) -eq 'user-guid'
        }
        Should -Invoke New-GraphGetRequest -Times 1 -Exactly -ParameterFilter {
            $uri -like "*/Mailbox('user-guid')/Exchange.GetMailboxStatistics()" -and $extraHeaders['X-AnchorMailbox'] -eq 'Oid:user-guid@tenant-guid'
        }
    }

    It 'resolves an object-id forward and send-on-behalf trustees with one lookup, never reading every user' {
        Set-Mailbox -ForwardingAddress '11111111-1111-1111-1111-111111111111'
        $script:Mailbox | Add-Member -NotePropertyName GrantSendOnBehalfTo -NotePropertyValue @('22222222-2222-2222-2222-222222222222', '33333333-3333-3333-3333-333333333333') -Force

        $Body = (Invoke-ListUserMailboxDetails -Request (New-DetailsRequest)).Body[0]

        $Body.ForwardingAddress | Should -Be 'boss@contoso.com'
        @($Body.Permissions.Where({ $_.AccessRights -eq 'SendOnBehalf' }).User) | Should -Be @('delegate@contoso.com', '33333333-3333-3333-3333-333333333333')
        Should -Invoke New-GraphPOSTRequest -Times 1 -Exactly -ParameterFilter { $uri -like '*/directoryObjects/getByIds*' }
        Should -Invoke New-ExoRequest -Times 0 -Exactly
    }

    It 'resolves cached users from the users cache and asks Graph only for the rest' {
        Set-Mailbox -ForwardingAddress '11111111-1111-1111-1111-111111111111'
        $script:Mailbox | Add-Member -NotePropertyName GrantSendOnBehalfTo -NotePropertyValue @('22222222-2222-2222-2222-222222222222') -Force
        Mock -CommandName New-CIPPDbRequest -MockWith {
            [pscustomobject]@{ id = '11111111-1111-1111-1111-111111111111'; userPrincipalName = 'boss@contoso.com' }
        } -ParameterFilter { $Type -eq 'Users' -and @($Id) -eq '11111111-1111-1111-1111-111111111111' }

        $Body = (Invoke-ListUserMailboxDetails -Request (New-DetailsRequest)).Body[0]

        $Body.ForwardingAddress | Should -Be 'boss@contoso.com'
        @($Body.Permissions.Where({ $_.AccessRights -eq 'SendOnBehalf' }).User) | Should -Be @('delegate@contoso.com')
        Should -Invoke New-CIPPDbRequest -Times 2 -Exactly -ParameterFilter { @($Id).Count -eq 1 }
        Should -Invoke New-GraphPOSTRequest -Times 1 -Exactly -ParameterFilter {
            $uri -like '*/directoryObjects/getByIds*' -and "$(($body | ConvertFrom-Json).ids)" -eq '22222222-2222-2222-2222-222222222222'
        }
    }

    It 'makes no Graph lookup when every referenced user is cached' {
        $script:Mailbox | Add-Member -NotePropertyName GrantSendOnBehalfTo -NotePropertyValue @('22222222-2222-2222-2222-222222222222') -Force
        Mock -CommandName New-CIPPDbRequest -MockWith { [pscustomobject]@{ id = $Id[0]; userPrincipalName = 'delegate@contoso.com' } }

        $Body = (Invoke-ListUserMailboxDetails -Request (New-DetailsRequest)).Body[0]

        @($Body.Permissions.Where({ $_.AccessRights -eq 'SendOnBehalf' }).User) | Should -Be @('delegate@contoso.com')
        Should -Invoke New-GraphPOSTRequest -Times 0 -Exactly
    }

    It 'makes no user lookup when the mailbox has no forwarding or delegates' {
        $null = Invoke-ListUserMailboxDetails -Request (New-DetailsRequest)

        Should -Invoke New-GraphPOSTRequest -Times 0 -Exactly -ParameterFilter { $uri -like '*/directoryObjects/getByIds*' }
        Should -Invoke New-ExoRequest -Times 0 -Exactly
    }

    It 'returns the UPN and no contact when the forward resolves to a user' {
        Set-Mailbox -ForwardingAddress 'boss'

        $Body = (Invoke-ListUserMailboxDetails -Request (New-DetailsRequest)).Body[0]

        $Body.ForwardingAddress | Should -Be 'boss@contoso.com'
        $Body.ForwardingContact | Should -BeNullOrEmpty
    }

    It 'passes an internal forward that is already an address through, with no contact' {
        Set-Mailbox -ForwardingAddress 'shared@contoso.com'

        $Body = (Invoke-ListUserMailboxDetails -Request (New-DetailsRequest)).Body[0]

        $Body.ForwardingAddress | Should -Be 'shared@contoso.com'
        $Body.ForwardingContact | Should -BeNullOrEmpty
    }

    It 'keeps the raw value and no contact when nothing matches' {
        Set-Mailbox -ForwardingAddress 'Unknown Recipient'

        $Body = (Invoke-ListUserMailboxDetails -Request (New-DetailsRequest)).Body[0]

        $Body.ForwardingAddress | Should -Be 'Unknown Recipient'
        $Body.ForwardingContact | Should -BeNullOrEmpty
    }

    It 'keeps the raw value and no contact when the recipient lookup fails' {
        Set-Mailbox -ForwardingAddress 'Ann Contact'
        Mock -CommandName New-ExoRequest -MockWith { throw 'Exchange down' } -ParameterFilter { $cmdlet -eq 'Get-Recipient' }

        $Body = (Invoke-ListUserMailboxDetails -Request (New-DetailsRequest)).Body[0]

        $Body.ForwardingAddress | Should -Be 'Ann Contact'
        $Body.ForwardingContact | Should -BeNullOrEmpty
    }

    It 'returns the external address unchanged and no contact for external forwarding' {
        Set-Mailbox -ForwardingSmtpAddress 'smtp:someone@external.com'

        $Body = (Invoke-ListUserMailboxDetails -Request (New-DetailsRequest)).Body[0]

        $Body.ForwardingAddress | Should -Be 'someone@external.com'
        $Body.ForwardingContact | Should -BeNullOrEmpty
    }

    It 'returns nothing for either field when forwarding is off' {
        $Body = (Invoke-ListUserMailboxDetails -Request (New-DetailsRequest)).Body[0]

        $Body.ForwardingAddress | Should -BeNullOrEmpty
        $Body.ForwardingContact | Should -BeNullOrEmpty
        $Body.Contains('ForwardingContact') | Should -BeTrue
    }
}

Describe 'Invoke-ListUserMailboxDetails - regional settings' {
    BeforeEach {
        Set-Mailbox
        Mock -CommandName Get-CIPPTable -MockWith { @{} }
        Mock -CommandName Get-CIPPAzDataTableEntity -MockWith { $null }
        Mock -CommandName New-CIPPDbRequest -MockWith { $null }
        Mock -CommandName Get-CIPPAutoExpandingArchiveState -MockWith { @{ AutoExpandingArchive = $false; AutoExpandingArchiveScope = $null } }
        Mock -CommandName New-ExoBulkRequest -MockWith { [pscustomobject]@{ 'Get-Mailbox' = $script:Mailbox } }
        Mock -CommandName New-GraphGetRequest -MockWith { [pscustomobject]@{ ItemCount = 0; TotalItemSize = '0 GB' } }
    }

    It 'returns language, time zone and working hours read app-only' {
        Mock -CommandName New-GraphGetRequest -ParameterFilter { $uri -like '*/users/user-guid/mailboxSettings' } -MockWith {
            [pscustomobject]@{
                language     = [pscustomobject]@{ locale = 'en-GB'; displayName = 'English (United Kingdom)' }
                timeZone     = 'GMT Standard Time'
                workingHours = [pscustomobject]@{ daysOfWeek = @('tuesday', 'thursday'); startTime = '07:30:00.0000000'; endTime = '15:30:00.0000000'; timeZone = [pscustomobject]@{ name = 'GMT Standard Time' } }
            }
        }

        $Regional = (Invoke-ListUserMailboxDetails -Request (New-DetailsRequest)).Body[0].RegionalConfiguration

        $Regional.Language | Should -Be 'English (United Kingdom)'
        $Regional.TimeZone | Should -Be 'GMT Standard Time'
        $Regional.WorkDays | Should -Be @('tuesday', 'thursday')
        $Regional.WorkingHoursStart | Should -Be '07:30'
        $Regional.WorkingHoursEnd | Should -Be '15:30'
        Should -Invoke New-GraphGetRequest -Times 1 -Exactly -ParameterFilter { $uri -like '*/mailboxSettings' -and $AsApp -eq $true }
    }

    It 'still returns the mailbox when the settings cannot be read' {
        Mock -CommandName New-GraphGetRequest -ParameterFilter { $uri -like '*/mailboxSettings' } -MockWith { throw 'Access denied' }

        $Body = (Invoke-ListUserMailboxDetails -Request (New-DetailsRequest)).Body[0]

        $Body.RegionalConfiguration.TimeZone | Should -BeNullOrEmpty
        @($Body.RegionalConfiguration.WorkDays).Count | Should -Be 0
    }
}

Describe 'Invoke-ListUserMailboxDetails - archive statistics' {
    BeforeEach {
        Set-Mailbox
        $script:Mailbox.ArchiveGuid = '44444444-4444-4444-4444-444444444444'
        $script:CachedAt = [datetimeoffset]'2026-12-14T01:45:00Z'
        Mock -CommandName Get-CIPPTable -MockWith { @{} }
        Mock -CommandName Get-CIPPAzDataTableEntity -MockWith {
            [pscustomobject]@{ Timestamp = $script:CachedAt; Data = '{"ArchiveSize":2147483648,"ArchiveItemCount":1200}' }
        }
        Mock -CommandName New-CIPPDbRequest -MockWith { $null }
        Mock -CommandName Get-CIPPAutoExpandingArchiveState -MockWith { @{ AutoExpandingArchive = $false; AutoExpandingArchiveScope = $null } }
        Mock -CommandName Get-ExoOnlineStringBytes -MockWith { 5GB }
        Mock -CommandName New-ExoBulkRequest -MockWith {
            [pscustomobject]@{
                'Get-Mailbox'           = $script:Mailbox
                'Get-MailboxStatistics' = [pscustomobject]@{ ItemCount = 3400; TotalItemSize = '5 GB (5,368,709,120 bytes)' }
            }
        }
        Mock -CommandName New-GraphGetRequest -MockWith { [pscustomobject]@{ ItemCount = 0; TotalItemSize = '0 GB' } }
    }

    It 'reads the archive numbers from the reporting row by default and says when it was cached' {
        $Body = (Invoke-ListUserMailboxDetails -Request (New-DetailsRequest)).Body[0]

        $Body.TotalArchiveItemSize | Should -Be 2
        $Body.TotalArchiveItemCount | Should -Be 1200
        $Body.ArchiveStatsCachedAt | Should -Be $script:CachedAt
        Should -Invoke New-ExoBulkRequest -Times 1 -Exactly -ParameterFilter {
            @($CmdletArray).CmdletInput.CmdletName -notcontains 'Get-MailboxStatistics'
        }
    }

    It 'reads the archive numbers live when UseReportDB is false' {
        $Request = New-DetailsRequest
        $Request.Query | Add-Member -NotePropertyName UseReportDB -NotePropertyValue 'false'

        $Body = (Invoke-ListUserMailboxDetails -Request $Request).Body[0]

        $Body.TotalArchiveItemSize | Should -Be 5
        $Body.TotalArchiveItemCount | Should -Be 3400
        $Body.ArchiveStatsCachedAt | Should -BeNullOrEmpty
        Should -Invoke New-ExoBulkRequest -Times 1 -Exactly -ParameterFilter {
            $Stats = @($CmdletArray).CmdletInput.Where({ $_.CmdletName -eq 'Get-MailboxStatistics' })
            $Stats.Count -eq 1 -and $Stats[0].Parameters.Archive -eq $true -and $Stats[0].Parameters.Identity -eq 'user-guid'
        }
    }
}
