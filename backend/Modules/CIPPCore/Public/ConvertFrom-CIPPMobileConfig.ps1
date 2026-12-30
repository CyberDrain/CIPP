function ConvertFrom-CIPPMobileConfig {
    <#
    .SYNOPSIS
        Converts a macOS configuration profile (.mobileconfig) into an Intune settings catalog policy.
    .DESCRIPTION
        Matches each payload's keys by path to the macOS setting definitions in Config/intuneMacOSDefinitions.json. Apple payloads map onto their settings catalog payloads, and preference domains Intune models
        (Microsoft Defender, Edge, Office, AutoUpdate, OneDrive, Outlook) onto their preference settings, whether the
        profile writes them as their own payload or inside a Custom Settings (ManagedClient preferences) payload.
        A payload only moves to the settings catalog when every key in it converts; the others are kept, unchanged, in
        a custom configuration profile, so nothing in the profile is lost or split across two policies.
    .PARAMETER Bytes
        The profile file: XML, or signed (CMS).
    .FUNCTIONALITY
        Internal
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)][byte[]]$Bytes,
        [string]$FileName
    )

    if ($Bytes.Length -ge 8 -and [System.Text.Encoding]::ASCII.GetString($Bytes, 0, 8) -eq 'bplist00') {
        throw [System.ArgumentException]::new('This profile is a binary property list. Convert it to XML first (plutil -convert xml1 on a Mac) and upload it again.')
    }
    $Start = 0
    while ($Start -lt $Bytes.Length -and $Bytes[$Start] -in 0xEF, 0xBB, 0xBF, 0x20, 0x09, 0x0A, 0x0D) { $Start++ }
    if ($Start -ge $Bytes.Length -or ($Bytes[$Start] -ne 0x3C -and $Bytes[$Start] -notin 0xFF, 0xFE)) {
        # A signed profile wraps the XML in CMS. The signature is not checked: Intune signs what it deploys.
        try {
            $Cms = [System.Security.Cryptography.Pkcs.SignedCms]::new()
            $Cms.Decode($Bytes)
            $Bytes = $Cms.ContentInfo.Content
        } catch {
            throw [System.ArgumentException]::new('This file is not a configuration profile. Upload a .mobileconfig file.')
        }
    }
    $Doc = [System.Xml.XmlDocument]::new()
    try {
        $Doc.Load([System.Xml.XmlReader]::Create([System.IO.MemoryStream]::new($Bytes), [System.Xml.XmlReaderSettings]@{ DtdProcessing = 'Ignore'; XmlResolver = $null }))
    } catch {
        throw [System.ArgumentException]::new("This profile is not valid XML: $($_.Exception.InnerException.Message ?? $_.Exception.Message)")
    }

    # Keys are case-sensitive, as macOS reads them.
    $TopDict = $Doc.DocumentElement.SelectSingleNode('dict')
    $Top = [System.Collections.Specialized.OrderedDictionary]::new([StringComparer]::Ordinal)
    $Key = $null
    foreach ($Node in @($TopDict.ChildNodes)) {
        if ($Node -isnot [System.Xml.XmlElement]) { continue }
        if ($Node.LocalName -eq 'key') { $Key = $Node.InnerText } elseif ($null -ne $Key) { $Top[$Key] = $Node; $Key = $null }
    }
    if (-not $Top['PayloadType']) { throw [System.ArgumentException]::new('This profile has no PayloadType, so macOS cannot install it.') }
    # Some tools write a payload type at the top instead of Configuration; the payloads are still in PayloadContent.
    $IsWrapper = $Top['PayloadType'].InnerText -eq 'Configuration' -or $Top['PayloadContent'].LocalName -eq 'array'
    $PayloadDicts = if ($IsWrapper) { @(@($Top['PayloadContent'].ChildNodes).Where({ $_ -is [System.Xml.XmlElement] -and $_.LocalName -eq 'dict' })) } else { @($TopDict) }
    if ($PayloadDicts.Count -eq 0) { throw [System.ArgumentException]::new('This profile has no payloads.') }
    $ProfileName = $Top['PayloadDisplayName'].InnerText
    if (-not $ProfileName) { $ProfileName = if ($FileName) { [System.IO.Path]::GetFileNameWithoutExtension($FileName) } else { 'Imported profile' } }

    $Payloads = @(foreach ($Dict in $PayloadDicts) {
        $Map = [System.Collections.Specialized.OrderedDictionary]::new([StringComparer]::Ordinal)
        $Key = $null
        foreach ($Node in @($Dict.ChildNodes)) {
            if ($Node -isnot [System.Xml.XmlElement]) { continue }
            if ($Node.LocalName -eq 'key') { $Key = $Node.InnerText } elseif ($null -ne $Key) { $Map[$Key] = $Node; $Key = $null }
        }
        $Type = "$($Map['PayloadType'].InnerText)"
        @{ Dict = $Dict; Map = $Map; Type = $Type; Name = if ($Map['PayloadDisplayName'].InnerText) { $Map['PayloadDisplayName'].InnerText } else { $Type } }
    })

    # Setting definitions are the same in every tenant; Update-IntuneCollection.ps1 writes the macOS ones.
    $Path = Join-Path $env:CIPPRootPath 'Config/intuneMacOSDefinitions.json'
    $Defs = @{}
    foreach ($Def in ([System.IO.File]::ReadAllText($Path) | ConvertFrom-Json)) { $Defs[$Def.id] = $Def }

    # Paths as the profile writes them: Apple settings from their payload, preference settings from their domain.
    $Rel = @{}
    $Domains = @{}
    $Roots = @{}
    foreach ($Def in $Defs.Values) {
        if ($Def.id.StartsWith('com.apple.managedclient.preferences_')) {
            if ($Def.baseUri -notmatch '^PayloadContent/([^/]+)/Forced/\[0\]/mcx_preference_settings/?(.*)$') { continue }
            $Domain = $Matches[1].ToLowerInvariant()
            $Rel[$Def.id] = "$(if ($Matches[2]) { "$($Matches[2])/" })$($Def.offsetUri)".ToLowerInvariant()
            if (-not $Domains[$Domain]) { $Domains[$Domain] = [System.Collections.Generic.List[string]]::new() }
            $Domains[$Domain].Add($Def.id)
            continue
        }
        $Rel[$Def.id] = "$($Def.offsetUri)".ToLowerInvariant()
        if ($Def.id -eq $Def.rootDefinitionId -and -not $Def.dependentOn) {
            if (-not $Roots[$Rel[$Def.id]]) { $Roots[$Rel[$Def.id]] = [System.Collections.Generic.List[object]]::new() }
            $Roots[$Rel[$Def.id]].Add($Def)
        }
    }
    # Keys Intune has no setting for whose absence changes nothing on a Mac.
    $Optional = @(
        @{ Path = 'services/*/`[{0}`]/comment'; Note = 'A comment only; Intune has no field for it.' }
        @{ Path = 'notificationsettings/`[{0}`]/showincarplay'; Note = 'Applies to iPhone and iPad only.' }
        @{ Path = 'filterbrowsers'; Value = 'false'; Note = "False is Apple's default, so leaving it out changes nothing." }
    )
    $Context = @{ Defs = $Defs; Rel = $Rel; Scopes = @{}; Optional = $Optional; Problems = $null; Converted = $null }

    $Settings = [System.Collections.Generic.List[object]]::new()
    $UsedRoots = [System.Collections.Generic.HashSet[string]]::new()
    $Migrated = [System.Collections.Generic.List[object]]::new()
    $NotMigrated = [System.Collections.Generic.List[object]]::new()
    $Summary = [System.Collections.Generic.List[object]]::new()
    $KeepIndex = [System.Collections.Generic.HashSet[int]]::new()
    for ($Index = 0; $Index -lt $Payloads.Count; $Index++) {
        $Payload = $Payloads[$Index]
        $Type = $Payload.Type.ToLowerInvariant()
        $Problems = [System.Collections.Generic.List[object]]::new()
        $Converted = [System.Collections.Generic.List[object]]::new()
        $Built = [System.Collections.Generic.List[object]]::new()

        # Units of work: the payload, or each Forced preference set of a Custom Settings payload.
        $Units = [System.Collections.Generic.List[object]]::new()
        if ($Type -eq 'com.apple.managedclient.preferences') {
            $Key = $null
            foreach ($DomainNode in @($Payload.Map['PayloadContent'].ChildNodes)) {
                if ($DomainNode -isnot [System.Xml.XmlElement]) { continue }
                if ($DomainNode.LocalName -eq 'key') { $Key = $DomainNode.InnerText; continue }
                if ($null -eq $Key) { continue }
                $Domain = $Key
                $Key = $null
                $Name = $null
                foreach ($Node in @($DomainNode.ChildNodes)) {
                    if ($Node -isnot [System.Xml.XmlElement]) { continue }
                    if ($Node.LocalName -eq 'key') { $Name = $Node.InnerText; continue }
                    if ($Name -ne 'Forced') {
                        $Problems.Add([PSCustomObject]@{ setting = "$Domain/$Name"; value = $null; reason = "Intune's settings catalog only applies Forced preferences." })
                        continue
                    }
                    foreach ($Set in @(@($Node.ChildNodes).Where({ $_ -is [System.Xml.XmlElement] -and $_.LocalName -eq 'dict' }))) {
                        $Inner = $null
                        foreach ($Child in @($Set.ChildNodes)) { if ($Child -is [System.Xml.XmlElement] -and $Child.LocalName -eq 'dict') { $Inner = $Child } }
                        # An Apple domain set through Custom Settings (com.apple.dock) converts like its own payload.
                        if ($Inner -and $Roots[$Domain.ToLowerInvariant()]) { $Units.Add(@{ Apple = $Roots[$Domain.ToLowerInvariant()]; Type = $Domain.ToLowerInvariant(); Dict = $Inner }) }
                        elseif ($Inner) { $Units.Add(@{ Domain = $Domain; Dict = $Inner }) }
                    }
                }
            }
        } elseif ($Roots[$Type]) {
            $Units.Add(@{ Apple = $Roots[$Type]; Type = $Type; Dict = $Payload.Dict })
        } else {
            $Units.Add(@{ Domain = $Payload.Type; Dict = $Payload.Dict })
        }

        foreach ($Unit in $Units) {
            if ($Unit.Apple) {
                # A payload split over several roots (MCX) takes all of them; alternative roots (Kerberos SSO) compete.
                $Attempts = @(
                    foreach ($Root in $Unit.Apple) { @{ Roots = @($Root); Group = $Root } }
                    if ($Unit.Apple.Count -gt 1) { @{ Roots = @($Unit.Apple); Group = @{ id = "all:$($Unit.Type)"; childIds = @(foreach ($Root in $Unit.Apple) { $Root.childIds }) } } }
                )
                $Best = $null
                foreach ($Attempt in $Attempts) {
                    $Context.Problems = [System.Collections.Generic.List[object]]::new()
                    $Context.Converted = [System.Collections.Generic.List[object]]::new()
                    $Instances = @(ConvertFrom-CIPPPlistDict -Dict $Unit.Dict -Group $Attempt.Group -Context $Context)
                    $Result = @{ Attempt = $Attempt; Instances = $Instances; Problems = $Context.Problems; Converted = $Context.Converted }
                    if (-not $Best -or $Result.Problems.Count -lt $Best.Problems.Count -or ($Result.Problems.Count -eq $Best.Problems.Count -and $Result.Converted.Count -gt $Best.Converted.Count)) { $Best = $Result }
                }
                $Problems.AddRange($Best.Problems)
                $Converted.AddRange($Best.Converted)
                foreach ($Root in $Best.Attempt.Roots) {
                    $Mine = @($Best.Instances.Where({ $Defs[$_.settingDefinitionId].rootDefinitionId -eq $Root.id }))
                    if ($Mine.Count) { $Built.Add(@{ Root = $Root.id; Instance = (New-CIPPCatalogSettingInstance -Definition $Root -Value @(, $Mine)) }) }
                }
                continue
            }
            $DomainIds = $Domains[$Unit.Domain.ToLowerInvariant()]
            if (-not $DomainIds) {
                $Problems.Add([PSCustomObject]@{ setting = $Unit.Domain; value = $null; reason = "Intune's settings catalog has no settings for $($Unit.Domain)." })
                continue
            }
            $Context.Problems = [System.Collections.Generic.List[object]]::new()
            $Context.Converted = [System.Collections.Generic.List[object]]::new()
            foreach ($Instance in @(ConvertFrom-CIPPPlistDict -Dict $Unit.Dict -Group @{ id = "domain:$($Unit.Domain.ToLowerInvariant())"; childIds = @($DomainIds) } -Context $Context)) {
                $Built.Add(@{ Root = $Instance.settingDefinitionId; Instance = $Instance })
            }
            $Problems.AddRange($Context.Problems)
            $Converted.AddRange($Context.Converted)
        }

        if ($Problems.Count -eq 0 -and $Built.Count -eq 0) { $Problems.Add([PSCustomObject]@{ setting = $Payload.Type; value = $null; reason = 'This payload sets nothing Intune can hold.' }) }
        foreach ($Item in $Built) { if ($UsedRoots.Contains($Item.Root)) { $Problems.Add([PSCustomObject]@{ setting = $Payload.Type; value = $null; reason = 'An earlier payload in this profile already sets this; a settings catalog policy holds it once.' }); break } }

        if ($Problems.Count -eq 0) {
            foreach ($Item in $Built) { [void]$UsedRoots.Add($Item.Root); $Settings.Add($Item.Instance) }
            foreach ($Row in $Converted) { $Migrated.Add([PSCustomObject]@{ payload = $Payload.Name; setting = $Row.setting; value = $Row.value; note = $Row.note }) }
            $Summary.Add([PSCustomObject]@{ payload = $Payload.Name; type = $Payload.Type; result = 'Settings catalog'; reason = $null })
        } else {
            [void]$KeepIndex.Add($Index)
            foreach ($Row in $Problems) { $NotMigrated.Add([PSCustomObject]@{ payload = $Payload.Name; setting = $Row.setting; value = $Row.value; reason = $Row.reason }) }
            $Summary.Add([PSCustomObject]@{ payload = $Payload.Name; type = $Payload.Type; result = 'Custom profile'; reason = $Problems[0].reason })
        }
    }

    $Source = if ($FileName) { $FileName } else { $ProfileName }
    $Catalog = $null
    if ($Settings.Count) {
        $Policy = [ordered]@{
            name              = $ProfileName
            description       = "Converted from the configuration profile '$Source'."
            platforms         = 'macOS'
            technologies      = 'mdm,appleRemoteManagement'
            settings          = @(foreach ($Instance in $Settings) { [ordered]@{ '@odata.type' = '#microsoft.graph.deviceManagementConfigurationSetting'; settingInstance = $Instance } })
            templateReference = @{ templateId = '' }
        }
        $Catalog = [PSCustomObject]@{
            displayName  = $ProfileName
            description  = $Policy.description
            RawJSON      = [CIPP.CippJson]::ToJson($Policy, 40) ?? ($Policy | ConvertTo-Json -Depth 40 -Compress)
            settingCount = $Migrated.Count
        }
    }

    $Custom = $null
    if ($KeepIndex.Count) {
        # Every payload kept: the profile as uploaded. Otherwise a copy without the payloads that moved.
        $Xml = if ($KeepIndex.Count -eq $Payloads.Count) { $Bytes } else {
            $Copy = $Doc.CloneNode($true)
            $CopyTop = $Copy.DocumentElement.SelectSingleNode('dict')
            $Key = $null
            $Content = $null
            foreach ($Node in @($CopyTop.ChildNodes)) {
                if ($Node -isnot [System.Xml.XmlElement]) { continue }
                if ($Node.LocalName -eq 'key') { $Key = $Node.InnerText } elseif ($Key -ceq 'PayloadContent') { $Content = $Node; break } else { $Key = $null }
            }
            $CopyPayloads = @(@($Content.ChildNodes).Where({ $_ -is [System.Xml.XmlElement] -and $_.LocalName -eq 'dict' }))
            for ($Index = 0; $Index -lt $CopyPayloads.Count; $Index++) { if (-not $KeepIndex.Contains($Index)) { [void]$Content.RemoveChild($CopyPayloads[$Index]) } }
            $Writer = [System.IO.StringWriter]::new()
            $Copy.Save($Writer)
            [System.Text.Encoding]::UTF8.GetBytes($Writer.ToString().Replace('encoding="utf-16"', 'encoding="UTF-8"'))
        }
        $SafeName = ($ProfileName -replace '[^A-Za-z0-9._-]+', '-').Trim('-')
        if (-not $SafeName) { $SafeName = 'profile' }
        $CustomName = if ($Catalog) { "$ProfileName - Custom" } else { $ProfileName }
        $CustomPolicy = [ordered]@{
            '@odata.type'     = '#microsoft.graph.macOSCustomConfiguration'
            displayName       = $CustomName
            description       = if ($Catalog) { "The parts of the configuration profile '$Source' that the settings catalog cannot hold." } else { "The configuration profile '$Source'." }
            payloadName       = $CustomName
            payloadFileName   = "$($SafeName.Substring(0, [Math]::Min(60, $SafeName.Length))).mobileconfig"
            payload           = [Convert]::ToBase64String([byte[]]$Xml)
            deploymentChannel = if ($Top['PayloadScope'].InnerText -eq 'User') { 'userChannel' } else { 'deviceChannel' }
        }
        $Custom = [PSCustomObject]@{
            displayName  = $CustomName
            description  = $CustomPolicy.description
            RawJSON      = [CIPP.CippJson]::ToJson($CustomPolicy, 10) ?? ($CustomPolicy | ConvertTo-Json -Depth 10 -Compress)
            payloadCount = $KeepIndex.Count
        }
    }

    [PSCustomObject]@{
        displayName  = $ProfileName
        payloadCount = $Payloads.Count
        catalog      = $Catalog
        custom       = $Custom
        payloads     = @($Summary)
        migrated     = @($Migrated)
        notMigrated  = @($NotMigrated)
    }
}
