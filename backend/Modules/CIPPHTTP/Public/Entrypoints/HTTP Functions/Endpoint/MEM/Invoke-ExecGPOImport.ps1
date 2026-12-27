function Invoke-ExecGPOImport {
    <#
    .FUNCTIONALITY
        Entrypoint
    .ROLE
        Endpoint.MEM.ReadWrite
    .SYNOPSIS
        Convert a Group Policy export into an Intune settings catalog policy
    .DESCRIPTION
        Runs Group Policy analytics in the tenant for an exported GPO report (Get-GPOReport -ReportType Xml), converts
        the settings Intune supports into a settings catalog policy the way the Intune portal's Migrate step does, and
        returns it with the settings that could not be migrated. The temporary analytics report is deleted afterwards;
        nothing is saved or deployed.
    #>
    [CmdletBinding()]
    param($Request, $TriggerMetadata)

    $APIName = $Request.Params.CIPPEndpoint
    $Headers = $Request.Headers
    $TenantFilter = $Request.Body.tenantFilter.value ?? $Request.Body.tenantFilter
    # The GPO report XML file, base64 encoded
    $Content = $Request.Body.content
    $FileName = $Request.Body.fileName

    if (-not $TenantFilter) {
        return ([HttpResponseContext]@{ StatusCode = [HttpStatusCode]::BadRequest; Body = @{ Results = 'Choose the tenant to check the Group Policy report against.' } })
    }
    if (-not $Content) {
        return ([HttpResponseContext]@{ StatusCode = [HttpStatusCode]::BadRequest; Body = @{ Results = 'Upload a Group Policy report exported as XML.' } })
    }
    try { $Bytes = [Convert]::FromBase64String($Content) } catch {
        return ([HttpResponseContext]@{ StatusCode = [HttpStatusCode]::BadRequest; Body = @{ Results = 'The uploaded file could not be read. Upload the XML report again.' } })
    }

    # Security policy from the GPO itself: Group Policy analytics returns user rights by account name only, and leaves
    # most security options and password policy unmapped.
    $GpoSettings = @{ UserRights = @{}; Account = @{}; SecurityOptions = @{} }
    try {
        $Reader = [System.Xml.XmlReader]::Create([System.IO.MemoryStream]::new($Bytes), [System.Xml.XmlReaderSettings]@{ DtdProcessing = 'Prohibit'; XmlResolver = $null })
        $Doc = [System.Xml.XmlDocument]::new()
        $Doc.Load($Reader)
        $SecurityNs = 'http://www.microsoft.com/GroupPolicy/Settings/Security'
        $TypesNs = 'http://www.microsoft.com/GroupPolicy/Types'
        foreach ($Node in $Doc.GetElementsByTagName('UserRightsAssignment', $SecurityNs)) {
            $GpoSettings.UserRights[$Node.GetElementsByTagName('Name', $SecurityNs)[0].InnerText] = @(foreach ($Member in $Node.GetElementsByTagName('Member', $SecurityNs)) {
                    $Sid = $Member.GetElementsByTagName('SID', $TypesNs)[0].InnerText
                    if ($Sid) { "*$Sid" } else { $Member.GetElementsByTagName('Name', $TypesNs)[0].InnerText }
                })
        }
        foreach ($Node in $Doc.GetElementsByTagName('Account', $SecurityNs)) {
            $Number = $Node.GetElementsByTagName('SettingNumber', $SecurityNs)[0].InnerText
            $Boolean = $Node.GetElementsByTagName('SettingBoolean', $SecurityNs)[0].InnerText
            $GpoSettings.Account[$Node.GetElementsByTagName('Name', $SecurityNs)[0].InnerText] = if ($Number) { [int64]$Number } elseif ($Boolean) { [int64]($Boolean -eq 'true') }
        }
        foreach ($Node in $Doc.GetElementsByTagName('SecurityOptions', $SecurityNs)) {
            $Display = $Node.GetElementsByTagName('Display', $SecurityNs)[0]
            $DisplayName = if ($Display) { $Display.GetElementsByTagName('Name', $SecurityNs)[0].InnerText }
            $Name = $Node.GetElementsByTagName('SystemAccessPolicyName', $SecurityNs)[0].InnerText ?? $DisplayName
            if (-not $Name) { continue }
            $Number = $Node.GetElementsByTagName('SettingNumber', $SecurityNs)[0].InnerText
            $String = $Node.GetElementsByTagName('SettingString', $SecurityNs)[0].InnerText
            $Strings = $Node.GetElementsByTagName('SettingStrings', $SecurityNs)[0]
            $GpoSettings.SecurityOptions[$Name] = @{
                DisplayName = $DisplayName
                Number      = if ($Number) { [int64]$Number }
                String      = if ($null -ne $String) { $String -replace '^"(.*)"$', '$1' }
                Strings     = if ($Strings) { @(foreach ($Value in $Strings.GetElementsByTagName('Value', $SecurityNs)) { $Value.InnerText }) }
            }
        }
    } catch {
        $GpoSettings = @{}
    }

    $Base = 'https://graph.microsoft.com/beta/deviceManagement/groupPolicyMigrationReports'
    $ReportId = $null
    try {
        # A unique OU keeps this report from replacing one the tenant's own admins imported for the same GPO.
        $Body = @{ groupPolicyObjectFile = @{ ouDistinguishedName = "OU=CIPP-$([guid]::NewGuid())"; content = $Content } } | ConvertTo-Json -Compress
        $ReportId = (New-GraphPOSTRequest -uri "$Base/createMigrationReport" -tenantid $TenantFilter -type POST -body $Body).value
        if (-not $ReportId) { throw 'Intune did not accept the Group Policy report.' }
        $Report = New-GraphGetRequest -uri "$Base/$($ReportId)?`$expand=groupPolicySettingMappings,unsupportedGroupPolicyExtensions" -tenantid $TenantFilter -noPagination $true
        $Converted = ConvertFrom-CIPPGroupPolicyMigrationReport -Report $Report -TenantFilter $TenantFilter -GpoSettings $GpoSettings

        $Result = [PSCustomObject]@{
            displayName  = $Converted.displayName
            fileName     = $FileName
            tenantFilter = $TenantFilter
            settingCount = @($Converted.migrated).Count
            totalCount   = @($Converted.migrated).Count + @($Converted.notMigrated).Count
            RawJSON      = [CIPP.CippJson]::ToJson($Converted.policy, 30) ?? ($Converted.policy | ConvertTo-Json -Depth 30 -Compress)
            description  = $Converted.policy.description
            migrated     = $Converted.migrated
            notMigrated  = $Converted.notMigrated
        }
        Write-LogMessage -headers $Headers -API $APIName -tenant $TenantFilter -message "Converted Group Policy '$($Converted.displayName)': $($Result.settingCount) of $($Result.totalCount) settings can move to Intune" -Sev Info
        $StatusCode = [HttpStatusCode]::OK
        $Results = $Result
    } catch {
        $ErrorMessage = Get-CippException -Exception $_
        $Results = "Could not convert the Group Policy report $FileName : $($ErrorMessage.NormalizedError)"
        Write-LogMessage -headers $Headers -API $APIName -tenant $TenantFilter -message $Results -Sev Error -LogData $ErrorMessage
        $StatusCode = Get-CippErrorStatusCode -ErrorRecord $_
    } finally {
        if ($ReportId) {
            try {
                $null = New-GraphPOSTRequest -uri "$Base/$ReportId" -tenantid $TenantFilter -type DELETE -body ''
            } catch {
                Write-LogMessage -headers $Headers -API $APIName -tenant $TenantFilter -message "Could not remove the temporary Group Policy analytics report $ReportId" -Sev Warning -LogData (Get-CippException -Exception $_)
            }
        }
    }

    return ([HttpResponseContext]@{
            StatusCode = $StatusCode
            Body       = @{ Results = $Results }
        })
}
