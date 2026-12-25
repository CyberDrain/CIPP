function Set-CIPPBaselineGroupUnifiedSetting {
    <#
    .SYNOPSIS
        Writes name/value pairs to a tenant's Group.Unified directory setting, keeping every other value.
    .DESCRIPTION
        Shared by every baseline that writes Group.Unified. Reads the object live (a cached id can be
        stale), creates it from template 62375ab9-6b52-47ed-826b-58e47e0e304b with Microsoft's defaults
        when the tenant has none, then PATCHes the FULL values array (Graph rejects a partial one) with
        only the given names overridden. A named mutex per tenant serialises the read-modify-write, and is
        held until the write reads back (directory reads lag), so two baselines writing at once cannot undo
        each other. App-only: the object needs a Groups Administrator right the delegated identity rarely holds.
    .FUNCTIONALITY
        Internal
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)][string]$TenantFilter,
        # Setting name -> string value, e.g. @{ EnableGroupCreation = 'false' }
        [Parameter(Mandatory = $true)][hashtable]$Values
    )

    $TemplateId = '62375ab9-6b52-47ed-826b-58e47e0e304b'
    $Mutex = [System.Threading.Mutex]::new($false, "CIPP-GroupUnified-$($TenantFilter.ToLowerInvariant())")
    $Acquired = $false
    try {
        try {
            # Linux cannot wait on a named mutex and a second handle at once.
            while (-not $Mutex.WaitOne(500)) {
                if ($PSCmdlet.PipelineStopToken.IsCancellationRequested) { throw [System.OperationCanceledException]::new('Stopped while waiting for another Group.Unified update on this tenant.') }
            }
            $Acquired = $true
        } catch [System.Threading.AbandonedMutexException] {
            # The previous holder died without releasing; the wait still handed the mutex over.
            $Acquired = $true
        }

        $Live = $null
        foreach ($Setting in @(New-GraphGetRequest -uri 'https://graph.microsoft.com/beta/settings' -tenantid $TenantFilter)) {
            if ("$($Setting.displayName)" -eq 'Group.Unified') { $Live = $Setting; break }
        }
        if (-not $Live.id) {
            $Template = try {
                (New-GraphGetRequest -uri "https://graph.microsoft.com/beta/directorySettingTemplates/$TemplateId" -tenantid $TenantFilter).values
            } catch {
                '[{"name":"NewUnifiedGroupWritebackDefault","defaultValue":"true"},{"name":"EnableMIPLabels","defaultValue":"false"},{"name":"CustomBlockedWordsList","defaultValue":""},{"name":"EnableMSStandardBlockedWords","defaultValue":"false"},{"name":"ClassificationDescriptions","defaultValue":""},{"name":"DefaultClassification","defaultValue":""},{"name":"PrefixSuffixNamingRequirement","defaultValue":""},{"name":"AllowGuestsToBeGroupOwner","defaultValue":"false"},{"name":"AllowGuestsToAccessGroups","defaultValue":"true"},{"name":"GuestUsageGuidelinesUrl","defaultValue":""},{"name":"GroupCreationAllowedGroupId","defaultValue":""},{"name":"AllowToAddGuests","defaultValue":"true"},{"name":"UsageGuidelinesUrl","defaultValue":""},{"name":"ClassificationList","defaultValue":""},{"name":"EnableGroupCreation","defaultValue":"true"}]' | ConvertFrom-Json
            }
            $Defaults = foreach ($Entry in @($Template)) { @{ name = "$($Entry.name)"; value = "$($Entry.defaultValue)" } }
            $Body = ConvertTo-Json -Compress -Depth 10 -InputObject @{ templateId = $TemplateId; values = @($Defaults) }
            $Live = New-GraphPostRequest -tenantid $TenantFilter -uri 'https://graph.microsoft.com/beta/settings' -type POST -body $Body -AsApp $true
        }

        $PatchValues = foreach ($Entry in @($Live.values)) {
            $Name = "$($Entry.name)"
            @{ name = $Name; value = $(if ($Values.ContainsKey($Name)) { "$($Values[$Name])" } else { "$($Entry.value)" }) }
        }
        $Body = ConvertTo-Json -Compress -Depth 10 -InputObject @{ values = @($PatchValues) }
        $SettingUri = "https://graph.microsoft.com/beta/settings/$($Live.id)"
        try {
            $null = New-GraphPostRequest -tenantid $TenantFilter -uri $SettingUri -type PATCH -body $Body -AsApp $true
        } catch {
            # Directory replicas lag: a just-written or just-created object can briefly read as missing.
            if ($_.Exception.Message -notmatch 'does not exist') { throw }
            Start-Sleep -Seconds 5
            $null = New-GraphPostRequest -tenantid $TenantFilter -uri $SettingUri -type PATCH -body $Body -AsApp $true
        }

        # Hold the lock until the write reads back, so the next writer's read does not resend stale values.
        $Visible = $false
        for ($Attempt = 1; $Attempt -le 12 -and -not $Visible; $Attempt++) {
            Start-Sleep -Seconds 5
            $ReadBack = try { New-GraphGetRequest -uri $SettingUri -tenantid $TenantFilter } catch { $null }
            if (-not $ReadBack) { continue }
            $Visible = $true
            foreach ($Entry in @($ReadBack.values)) {
                if ($Values.ContainsKey("$($Entry.name)") -and "$($Entry.value)" -ne "$($Values["$($Entry.name)"])") { $Visible = $false; break }
            }
        }
        if (-not $Visible) {
            Write-LogMessage -API 'Baselines' -tenant $TenantFilter -message 'Group.Unified update was sent but did not read back within a minute; a baseline writing it straight after may resend older values.' -Sev 'Warning'
        }
    } finally {
        if ($Acquired) { $Mutex.ReleaseMutex() }
        $Mutex.Dispose()
    }
}
