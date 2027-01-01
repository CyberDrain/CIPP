function Push-IocLookupTenant {
    <#
        .FUNCTIONALITY
        Entrypoint
        .SYNOPSIS
        Searches one tenant for the indicators of an IOC lookup and records what was found and what was checked.
        .DESCRIPTION
        Addresses, ranges, user agents and application ids are looked for in the sign-in log. An app given by name is first looked up in the tenant and then treated as its application id. Addresses, and
        addresses inside a range that signed in, are looked for in the audit log. For an application id the
        tenant is also checked for the app itself, its permissions, secrets and certificates added to it, the changes made to it and what it changed
        in the directory. Only who, when, from where and which operation is kept: never what a file or message was.
    #>
    param($Item)

    $LookupId = [string]$Item.LookupId
    $CustomerId = [string]$Item.customerId
    $TenantFilter = [string]$Item.TenantFilter
    $ResultTable = Get-CIPPTable -TableName 'IocLookupResults'
    $State = @{ PartitionKey = $LookupId; RowKey = "T|$CustomerId"; Tenant = $CustomerId; Status = 'Running'; Matches = 0 }
    $Notes = [System.Collections.Generic.List[string]]::new()
    $Checks = [System.Collections.Generic.List[object]]::new()
    $MaxMatches = 2000

    try {
        $Table = Get-CIPPTable -TableName 'IocLookups'
        $Lookup = Get-CIPPAzDataTableEntity @Table -Filter "PartitionKey eq 'Lookup' and RowKey eq '$LookupId'"
        # deleted while it was queued
        if (-not $Lookup) { return }
        $null = Add-CIPPAzDataTableEntity @ResultTable -Entity $State -Force
        $From = ([datetimeoffset]$Lookup.StartDate).UtcDateTime
        $To = ([datetimeoffset]$Lookup.EndDate).UtcDateTime
        $FromText = $From.ToString('yyyy-MM-ddTHH:mm:ssZ')
        $ToText = $To.ToString('yyyy-MM-ddTHH:mm:ssZ')

        $Addresses = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::OrdinalIgnoreCase)
        $Apps = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::OrdinalIgnoreCase)
        $Networks = [System.Collections.Generic.List[object]]::new()
        $AppNames = [System.Collections.Generic.List[string]]::new()
        $AppLabel = @{}
        $NameProblems = [System.Collections.Generic.List[string]]::new()
        $Agents = [System.Collections.Generic.List[object]]::new()
        # one list of filter clauses per kind: a request only ever joins clauses on the same property
        $Clauses = @{ IP = [System.Collections.Generic.List[string]]::new(); Range = [System.Collections.Generic.List[string]]::new(); UserAgent = [System.Collections.Generic.List[string]]::new(); AppId = [System.Collections.Generic.List[string]]::new() }
        foreach ($Indicator in @([string]$Lookup.Indicators | ConvertFrom-Json)) {
            $Value = [string]$Indicator.Value
            $Quoted = ConvertTo-CIPPODataFilterValue -Value $Value -Type String
            switch ([string]$Indicator.Type) {
                'IP' { $null = $Addresses.Add($Value); $Clauses.IP.Add("ipAddress eq '$Quoted'") }
                'AppId' { $null = $Apps.Add($Value); $Clauses.AppId.Add("appId eq '$Quoted'") }
                'AppName' { $AppNames.Add($Value) }
                'UserAgent' {
                    # attackers change the version or wrap the name: Python-urllib/3.6 also finds Python-urllib/3.11
                    $Name = $Value -replace '[/ ]v?\d[\d.]*$'
                    if ($Name.Length -lt 4) { $Name = $Value }
                    $Agents.Add(@{ Value = $Value; Name = $Name })
                    $Clauses.UserAgent.Add("contains(userAgent,'$(ConvertTo-CIPPODataFilterValue -Value $Name -Type String)')")
                }
                'Range' {
                    $Networks.Add(@{ Value = $Value; Network = [System.Net.IPNetwork]::Parse($Value) })
                    # the log matches an address on its first characters: one prefix per /24, or per /16 for a whole /16
                    $Octets = $Value.Split('/')[0].Split('.')
                    $Bits = [int]$Value.Split('/')[1]
                    if ($Bits -eq 16) { $Clauses.Range.Add("startswith(ipAddress,'$($Octets[0]).$($Octets[1]).')") } else {
                        $Count = if ($Bits -ge 24) { 1 } else { [int][math]::Pow(2, 24 - $Bits) }
                        for ($Third = [int]$Octets[2]; $Third -lt [int]$Octets[2] + $Count; $Third++) { $Clauses.Range.Add("startswith(ipAddress,'$($Octets[0]).$($Octets[1]).$Third.')") }
                    }
                }
            }
        }

        if ($AppNames.Count -gt 0) {
            # a notice often names an app without its id: find the apps in this tenant whose name starts with it
            $NameRequests = @(for ($i = 0; $i -lt $AppNames.Count; $i++) { @{ id = "n$i"; method = 'GET'; url = "servicePrincipals?`$filter=startswith(displayName,'$(ConvertTo-CIPPODataFilterValue -Value $AppNames[$i] -Type String)')&`$select=appId,displayName&`$top=20" } })
            foreach ($Response in @(New-GraphBulkRequest -Requests $NameRequests -tenantid $TenantFilter -asapp $true -Version 'beta')) {
                if ([int]$Response.status -ge 400) { $NameProblems.Add([string]$Response.body.error.message); continue }
                $Name = $AppNames[[int]([string]$Response.id).Substring(1)]
                foreach ($Principal in @($Response.body.value)) {
                    if (-not $Principal.appId -or -not $Apps.Add([string]$Principal.appId)) { continue }
                    $AppLabel[[string]$Principal.appId] = "AppName: $Name"
                    $Clauses.AppId.Add("appId eq '$($Principal.appId)'")
                }
            }
        }

        $Window = "createdDateTime ge $FromText and createdDateTime le $ToText"
        $Kinds = [ordered]@{ interactiveUser = 'Interactive sign-in'; nonInteractiveUser = 'Non-interactive sign-in'; servicePrincipal = 'App sign-in' }
        $Requests = [System.Collections.Generic.List[object]]::new()
        $KindOf = @{}
        foreach ($List in $Clauses.Values) {
            for ($i = 0; $i -lt $List.Count; $i += 10) {
                $Any = $List.GetRange($i, [math]::Min(10, $List.Count - $i)) -join ' or '
                foreach ($Kind in $Kinds.Keys) {
                    $RequestId = "r$($Requests.Count)"
                    $KindOf[$RequestId] = $Kinds[$Kind]
                    # no `$select: the log refuses a field list on background sign-ins (Unsupported Query)
                    $Requests.Add(@{ id = $RequestId; method = 'GET'; url = "auditLogs/signIns?`$filter=($Any) and $Window and signInEventTypes/any(t: t eq '$Kind')&`$top=999" })
                }
            }
        }

        $Rows = [System.Collections.Generic.List[object]]::new()
        $SeenSignIns = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::Ordinal)
        # addresses to look for in the audit log: the single ones, and those inside a range that signed in
        $AuditAddresses = [System.Collections.Generic.HashSet[string]]::new($Addresses, [System.StringComparer]::OrdinalIgnoreCase)
        $Failed = 0
        $NoLicence = $false
        $SignInNotes = [System.Collections.Generic.List[string]]::new()
        $Responses = @(New-GraphBulkRequest -Requests @($Requests) -tenantid $TenantFilter -asapp $true -Version 'beta')
        foreach ($Response in $Responses) {
            if ([int]$Response.status -ge 400) {
                $Failed++
                $Reason = [string]$Response.body.error.message
                $Note = if ($Reason -match 'premium license|RequestFromNonPremiumTenant') { $NoLicence = $true; 'The sign-in log was not searched: this tenant has no Microsoft Entra ID P1 or P2 licence.' } else { "Part of the sign-in log could not be searched: $Reason" }
                if (-not $SignInNotes.Contains($Note)) { $SignInNotes.Add($Note) }
                continue
            }
            if ($Response.PagingIncomplete) { $Note = 'The sign-in log had more matches than could be read; the list is not complete.'; if (-not $SignInNotes.Contains($Note)) { $SignInNotes.Add($Note) } }
            foreach ($SignIn in @($Response.body.value)) {
                if (-not $SignIn -or -not $SeenSignIns.Add([string]$SignIn.id)) { continue }
                # a prefix asked for a whole /24: keep only what one of the indicators really covers
                $Address = [string]$SignIn.ipAddress
                $Agent = [string]$SignIn.userAgent
                $Found = if ($Addresses.Contains($Address)) { $Address } elseif ($Apps.Contains([string]$SignIn.appId)) { [string]$SignIn.appId }
                if (-not $Found) { foreach ($Entry in $Agents) { if ($Agent.Contains($Entry.Name, [System.StringComparison]::OrdinalIgnoreCase)) { $Found = $Entry.Value; break } } }
                if (-not $Found -and $Networks.Count -gt 0) {
                    $Parsed = $null
                    if ([System.Net.IPAddress]::TryParse($Address, [ref]$Parsed)) { foreach ($Range in $Networks) { if ($Range.Network.Contains($Parsed)) { $Found = $Range.Value; $null = $AuditAddresses.Add($Address); break } } }
                }
                if (-not $Found) { continue }
                $Rows.Add(@{
                        Time        = [string]$SignIn.createdDateTime
                        Source      = $KindOf[[string]$Response.id]
                        Account     = if ($SignIn.userPrincipalName) { [string]$SignIn.userPrincipalName } else { [string]$SignIn.servicePrincipalName }
                        Application = [string]$SignIn.appDisplayName
                        Address     = $Address
                        Country     = [string]$SignIn.location.countryOrRegion
                        UserAgent   = $Agent
                        Operation   = if ([int]$SignIn.status.errorCode -eq 0) { 'Signed in' } else { 'Sign-in that did not succeed' }
                        Result      = if ([int]$SignIn.status.errorCode -eq 0) { 'Succeeded' } else { "Failed ($($SignIn.status.errorCode))" }
                        Indicator   = $AppLabel[$Found] ?? $Found
                    })
            }
        }
        foreach ($Note in $SignInNotes) { $Notes.Add($Note) }
        $Checks.Add(@{ Check = 'SignIns'; Status = if ($NoLicence) { 'Unavailable' } elseif ($SignInNotes.Count -gt 0) { 'Partial' } else { 'Done' }; Note = $SignInNotes -join ' ' })

        if ($Addresses.Count + $Networks.Count -gt 0) {
            $Check = @{ Check = 'AuditLog'; Status = 'Done'; Note = '' }
            if ($AuditAddresses.Count -gt 0) {
                try {
                    $Audit = Search-CIPPBecAuditLog -TenantFilter $TenantFilter -StartDate $From -EndDate $To -IPAddresses @($AuditAddresses)
                    if (-not $Audit.Complete) { $Check.Status = 'Partial'; $Check.Note = "The audit log search stopped early ($($Audit.Cap)); the list may not be complete." }
                    foreach ($Record in $Audit.Records) {
                        $Data = $Record.AuditData
                        # an address can be stored with its port
                        $Address = [string]($Data.ClientIP ?? $Data.ClientIPAddress ?? $Data.ActorIpAddress)
                        $Bare = [string](ConvertTo-CIPPBecHostAddress -Address $Address)
                        $Found = if ($Addresses.Contains($Bare)) { $Bare } else { $Address }
                        $Parsed = $null
                        if (-not $Addresses.Contains($Bare) -and [System.Net.IPAddress]::TryParse($Bare, [ref]$Parsed)) { foreach ($Range in $Networks) { if ($Range.Network.Contains($Parsed)) { $Found = $Range.Value; break } } }
                        $Rows.Add(@{
                                Time      = ([datetime]$Record.CreationDate).ToString('o')
                                Source    = 'Audit log'
                                Account   = [string]$Record.UserId
                                Operation = [string]$Record.Operation
                                Address   = $Address
                                Result    = [string]$Data.ResultStatus
                                Indicator = $Found
                            })
                    }
                } catch {
                    $Check.Status = 'Failed'
                    $Check.Note = "The audit log could not be searched: $($_.Exception.Message)"
                }
            }
            if ($Check.Note) { $Notes.Add($Check.Note) }
            $Checks.Add($Check)
        }

        $Installed = 0
        if ($Apps.Count -gt 0 -or $AppNames.Count -gt 0) {
            $AuditWindow = "activityDateTime ge $FromText and activityDateTime le $ToText"
            $AppList = @($Apps)
            $AppRequests = [System.Collections.Generic.List[object]]::new()
            for ($i = 0; $i -lt $AppList.Count; $i += 15) {
                $In = @(foreach ($AppId in $AppList[$i..([math]::Min($i + 14, $AppList.Count - 1))]) { "'$AppId'" }) -join ','
                $AppRequests.Add(@{ id = "sp$i"; method = 'GET'; url = "servicePrincipals?`$filter=appId in ($In)&`$select=id,appId,displayName,accountEnabled,createdDateTime,passwordCredentials,keyCredentials" })
                # an app the tenant registered itself, such as one made for a vendor's single sign-on, keeps its secrets on the registration
                $AppRequests.Add(@{ id = "ap$i"; method = 'GET'; url = "applications?`$filter=appId in ($In)&`$select=id,appId,displayName,passwordCredentials,keyCredentials" })
            }
            foreach ($AppId in $AppList) { $AppRequests.Add(@{ id = "by|$AppId"; method = 'GET'; url = "auditLogs/directoryAudits?`$filter=initiatedBy/app/appId eq '$AppId' and $AuditWindow&`$top=999" }) }
            $AppProblems = @{ AppInstalled = [System.Collections.Generic.SortedSet[string]]::new(); AppCredentials = [System.Collections.Generic.SortedSet[string]]::new(); AppChanges = [System.Collections.Generic.SortedSet[string]]::new(); AppActivity = [System.Collections.Generic.SortedSet[string]]::new() }
            $SeenAudits = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::Ordinal)
            $Principals = [System.Collections.Generic.List[object]]::new()
            $Registrations = [System.Collections.Generic.List[object]]::new()
            $PrincipalIds = @{}
            $AuditRecords = [System.Collections.Generic.List[object]]::new()
            foreach ($Problem in $NameProblems) { $null = $AppProblems.AppInstalled.Add($Problem) }
            foreach ($Response in @(if ($AppRequests.Count -gt 0) { New-GraphBulkRequest -Requests @($AppRequests) -tenantid $TenantFilter -asapp $true -Version 'beta' })) {
                $Kind = ([string]$Response.id).Substring(0, 2)
                if ([int]$Response.status -ge 400) {
                    $null = $AppProblems[@{ sp = 'AppInstalled'; ap = 'AppCredentials'; by = 'AppActivity' }[$Kind]].Add([string]$Response.body.error.message)
                    continue
                }
                foreach ($Entry in @($Response.body.value)) {
                    if (-not $Entry) { continue }
                    switch ($Kind) {
                        'sp' { $Principals.Add($Entry); $PrincipalIds[[string]$Entry.appId] = [string]$Entry.id }
                        'ap' { $Registrations.Add($Entry) }
                        'by' { $AuditRecords.Add(@{ Record = $Entry; Kind = 'Done by the app'; AppId = ([string]$Response.id).Substring(3) }) }
                    }
                }
            }

            $Installed = $Principals.Count
            # secrets and certificates added in the period, on the app in the tenant or on its registration
            $SeenKeys = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::OrdinalIgnoreCase)
            foreach ($List in $Principals, $Registrations) {
                foreach ($App in $List) {
                    foreach ($Kind in 'passwordCredentials', 'keyCredentials') {
                        foreach ($Credential in @($App.$Kind)) {
                            if (-not $Credential.startDateTime -or -not $SeenKeys.Add([string]$Credential.keyId)) { continue }
                            $Started = ([datetimeoffset]$Credential.startDateTime).UtcDateTime
                            if ($Started -lt $From -or $Started -gt $To) { continue }
                            $Rows.Add(@{
                                    Time               = $Started.ToString('o')
                                    Source             = 'Credential added to the app'
                                    Account            = [string]$App.displayName
                                    Application        = [string]$App.displayName
                                    Operation          = if ($Kind -eq 'passwordCredentials') { 'Secret added' } else { 'Certificate added' }
                                    Detail             = (@($(if ($Credential.displayName) { "Named $($Credential.displayName)." }), $(if ($Credential.endDateTime) { "Valid until $(([datetimeoffset]$Credential.endDateTime).UtcDateTime.ToString('yyyy-MM-dd'))." })).Where({ $_ }) -join ' ')
                                    Indicator          = $AppLabel[[string]$App.appId] ?? [string]$App.appId
                                    AppId              = [string]$App.appId
                                    ServicePrincipalId = [string]$PrincipalIds[[string]$App.appId]
                                })
                        }
                    }
                }
            }

            if ($Principals.Count + $Registrations.Count -gt 0) {
                $DetailRequests = [System.Collections.Generic.List[object]]::new()
                foreach ($Registration in $Registrations) {
                    $DetailRequests.Add(@{ id = "ta|$($Registration.appId)"; method = 'GET'; url = "auditLogs/directoryAudits?`$filter=targetResources/any(t: t/id eq '$($Registration.id)') and $AuditWindow&`$top=999" })
                }
                foreach ($Principal in $Principals) {
                    $DetailRequests.Add(@{ id = "to|$($Principal.appId)"; method = 'GET'; url = "auditLogs/directoryAudits?`$filter=targetResources/any(t: t/id eq '$($Principal.id)') and $AuditWindow&`$top=999" })
                    $DetailRequests.Add(@{ id = "dg|$($Principal.appId)"; method = 'GET'; url = "servicePrincipals/$($Principal.id)/oauth2PermissionGrants" })
                    $DetailRequests.Add(@{ id = "ar|$($Principal.appId)"; method = 'GET'; url = "servicePrincipals/$($Principal.id)/appRoleAssignments" })
                }
                $Delegated = @{}
                $Granted = @{}
                foreach ($Response in @(New-GraphBulkRequest -Requests @($DetailRequests) -tenantid $TenantFilter -asapp $true -Version 'beta')) {
                    $Kind = ([string]$Response.id).Substring(0, 2)
                    $AppId = ([string]$Response.id).Substring(3)
                    if (-not $Delegated[$AppId]) { $Delegated[$AppId] = [System.Collections.Generic.SortedSet[string]]::new(); $Granted[$AppId] = [System.Collections.Generic.SortedSet[string]]::new() }
                    if ([int]$Response.status -ge 400) {
                        $null = $AppProblems[($Kind -in 'to', 'ta') ? 'AppChanges' : 'AppInstalled'].Add([string]$Response.body.error.message)
                        continue
                    }
                    foreach ($Entry in @($Response.body.value)) {
                        if (-not $Entry) { continue }
                        switch ($Kind) {
                            { $_ -in 'to', 'ta' } { $AuditRecords.Add(@{ Record = $Entry; Kind = 'Change to the app'; AppId = $AppId }) }
                            'dg' { foreach ($Scope in ([string]$Entry.scope).Split(' ', [System.StringSplitOptions]::RemoveEmptyEntries)) { $null = $Delegated[$AppId].Add($Scope) } }
                            'ar' { if ($Entry.resourceDisplayName) { $null = $Granted[$AppId].Add([string]$Entry.resourceDisplayName) } }
                        }
                    }
                }
                foreach ($Principal in $Principals) {
                    $AppId = [string]$Principal.appId
                    $Secrets = @($Principal.passwordCredentials).Count + @($Principal.keyCredentials).Count
                    $Scopes = @($Delegated[$AppId])
                    $Resources = @($Granted[$AppId])
                    $Detail = @(
                        if ($Secrets -gt 0) { "$Secrets secrets or certificates are set on it in this tenant." }
                        if ($Scopes.Count -gt 0) { "It can act for users with: $($Scopes -join ', ')." }
                        if ($Resources.Count -gt 0) { "It has its own permissions on: $($Resources -join ', ')." }
                        if ($Scopes.Count + $Resources.Count -eq 0) { 'It has no permissions in this tenant.' }
                    ) -join ' '
                    $Rows.Add(@{
                            Time        = [string]$Principal.createdDateTime
                            Source      = 'App in the tenant'
                            Account     = [string]$Principal.displayName
                            Application = [string]$Principal.displayName
                            Operation   = 'App is installed in this tenant'
                            Result      = if ($Principal.accountEnabled -eq $false) { 'Disabled' } else { 'Enabled' }
                            Detail      = $Detail
                            Indicator   = $AppLabel[$AppId] ?? $AppId
                            AppId              = $AppId
                            ServicePrincipalId = [string]$Principal.id
                        })
                }
            }

            foreach ($Entry in $AuditRecords) {
                $Record = $Entry.Record
                if (-not $SeenAudits.Add([string]$Record.id)) { continue }
                $Target = foreach ($Resource in @($Record.targetResources)) { if ($Resource) { $Resource; break } }
                $Rows.Add(@{
                        Time      = [string]$Record.activityDateTime
                        Source    = $Entry.Kind
                        Account   = [string]($Record.initiatedBy.user.userPrincipalName ?? $Record.initiatedBy.app.displayName)
                        Address   = [string]$Record.initiatedBy.user.ipAddress
                        Operation = [string]$Record.activityDisplayName
                        Result    = [string]$Record.result
                        Detail    = if ($Target) { "$($Target.type): $($Target.userPrincipalName ?? $Target.displayName)" } else { '' }
                        Indicator = $AppLabel[$Entry.AppId] ?? $Entry.AppId
                        AppId              = [string]$Entry.AppId
                        ServicePrincipalId = [string]$PrincipalIds[[string]$Entry.AppId]
                    })
            }
            foreach ($Name in 'AppInstalled', 'AppCredentials', 'AppChanges', 'AppActivity') {
                $Problems = @($AppProblems[$Name])
                $Checks.Add(@{ Check = $Name; Status = if ($Problems.Count -gt 0) { 'Partial' } else { 'Done' }; Note = $Problems -join ' ' })
                foreach ($Problem in $Problems) { $Notes.Add("An app check could not be completed: $Problem") }
            }
        }

        # what this tenant comes down to, for the summary
        $Reached = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::OrdinalIgnoreCase)
        $Tried = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::OrdinalIgnoreCase)
        $AppEvents = 0
        $Credentials = 0
        foreach ($Row in $Rows) {
            if ($Row.Source -in 'Change to the app', 'Done by the app') { $AppEvents++ }
            elseif ($Row.Source -eq 'Credential added to the app') { $Credentials++ }
            elseif ($Row.Source -eq 'App in the tenant') { continue }
            elseif ($Row.Source -eq 'Audit log' -or $Row.Result -eq 'Succeeded') { $null = $Reached.Add([string]$Row.Account) }
            else { $null = $Tried.Add([string]$Row.Account) }
        }
        $Tried.ExceptWith($Reached)
        $Finding = @(
            if ($Reached.Count -eq 1) { '1 account had activity' } elseif ($Reached.Count -gt 1) { "$($Reached.Count) accounts had activity" }
            if ($Tried.Count -eq 1) { 'Sign-in was tried on 1 account and did not succeed' } elseif ($Tried.Count -gt 1) { "Sign-in was tried on $($Tried.Count) accounts and did not succeed" }
            if ($Installed -eq 1) { '1 app from the list is installed' } elseif ($Installed -gt 1) { "$Installed apps from the list are installed" }
            if ($Credentials -eq 1) { '1 secret or certificate was added to those apps' } elseif ($Credentials -gt 1) { "$Credentials secrets or certificates were added to those apps" }
            if ($AppEvents -eq 1) { '1 change was made by or to those apps' } elseif ($AppEvents -gt 1) { "$AppEvents changes were made by or to those apps" }
        ) -join '. '
        $State.Finding = if ($Finding) { "$Finding." } else { '' }
        $State.Level = if ($Reached.Count + $AppEvents + $Credentials -gt 0) { 'Activity found' } elseif ($Installed -gt 0) { 'App installed' } elseif ($Tried.Count -gt 0) { 'Attempts only' } else { '' }
        $State.AccountsReached = $Reached.Count
        $State.AccountsTried = $Tried.Count
        $State.AppsInstalled = $Installed

        if ($Rows.Count -gt $MaxMatches) {
            $Notes.Add("This tenant has $($Rows.Count) matches; the newest $MaxMatches are kept.")
            $Rows.Sort([System.Comparison[object]] { param($A, $B) [string]::CompareOrdinal([string]$B.Time, [string]$A.Time) })
            $Rows.RemoveRange($MaxMatches, $Rows.Count - $MaxMatches)
        }
        for ($i = 0; $i -lt $Rows.Count; $i++) {
            $Rows[$i].PartitionKey = $LookupId
            $Rows[$i].RowKey = 'M|{0}|{1:D5}' -f $CustomerId, $i
            $Rows[$i].Tenant = $CustomerId
        }
        for ($i = 0; $i -lt $Rows.Count; $i += 100) {
            $null = Add-CIPPAzDataTableEntity @ResultTable -Entity @($Rows.GetRange($i, [math]::Min(100, $Rows.Count - $i))) -Force
        }

        $State.Status = if ($Requests.Count -gt 0 -and $Failed -eq $Requests.Count -and $Addresses.Count -eq 0 -and $Apps.Count -eq 0 -and $AppNames.Count -eq 0) { 'Failed' } else { 'Done' }
        $State.Matches = $Rows.Count
    } catch {
        $State.Status = 'Failed'
        $Notes.Add([string]$_.Exception.Message)
        Write-LogMessage -API 'IocLookup' -tenant $TenantFilter -message "The IOC lookup could not search $TenantFilter. $($_.Exception.Message)" -sev Error -LogData (Get-CippException -Exception $_)
    }

    $State.Notes = $Notes -join ' '
    $State.Checks = [string](ConvertTo-Json -InputObject @($Checks) -Compress -Depth 3)
    $State.FinishedAt = [datetime]::UtcNow.ToString('o')
    $null = Add-CIPPAzDataTableEntity @ResultTable -Entity $State -Force
}
