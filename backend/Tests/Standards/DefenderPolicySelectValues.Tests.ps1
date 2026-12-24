# The standards form saves select fields as { label, value } objects. The malware filter and safe attachment
# standards must compare and send the plain value, or a correctly configured tenant reports as drifted.

BeforeAll {
    $RepoRoot = Split-Path -Parent (Split-Path -Parent (Split-Path -Parent $PSCommandPath))
    $Standards = Join-Path $RepoRoot 'Modules/CIPPStandards/Public/Standards'

    function Test-CIPPStandardLicense { [CmdletBinding()] param($StandardName, $TenantFilter, $Preset, $RequiredCapabilities) $true }
    function New-ExoRequest { [CmdletBinding()] param($cmdlet, $cmdParams, $Select, $Anchor, $useSystemMailbox, $tenantid) }
    function Write-LogMessage { [CmdletBinding()] param($API, $tenant, $message, $sev, $headers, $LogData) }
    function Write-StandardsAlert { [CmdletBinding()] param($message, $object, $tenant, $standardName, $standardId) }
    function Set-CIPPStandardsCompareField { [CmdletBinding()] param($FieldName, $FieldValue, $CurrentValue, $ExpectedValue, $TenantFilter) }
    function Get-NormalizedError { [CmdletBinding()] param($Message) $Message }
    function ConvertTo-SafeArray { [CmdletBinding()] param($Field) @($Field) }

    foreach ($Name in 'SafeAttachmentPolicy', 'MalwareFilterPolicy') {
        . (Join-Path $Standards "Invoke-CIPPStandard$Name.ps1")
    }

    $script:FileTypes = @('ace', 'ani', 'apk', 'app', 'appx', 'arj', 'bat', 'cab', 'cmd', 'com', 'deb', 'dex', 'dll', 'docm', 'elf', 'exe', 'hta', 'img', 'iso', 'jar', 'jnlp', 'kext', 'lha', 'lib', 'library', 'lnk', 'lzh', 'macho', 'msc', 'msi', 'msix', 'msp', 'mst', 'pif', 'ppa', 'ppam', 'reg', 'rev', 'scf', 'scr', 'sct', 'sys', 'uif', 'vb', 'vbe', 'vbs', 'vxd', 'wsc', 'wsf', 'wsh', 'xll', 'xz', 'z')
    $script:Cases = @{
        MalwareFilterPolicy  = @{
            Fields  = @{ FileTypeAction = 'Reject'; QuarantineTag = 'AdminOnlyAccessPolicy' }
            Policy  = [pscustomobject]@{ Name = 'CIPP Default Malware Policy'; EnableFileFilter = $true; FileTypeAction = 'Reject'; FileTypes = $script:FileTypes; ZapEnabled = $true; QuarantineTag = 'AdminOnlyAccessPolicy'; EnableInternalSenderAdminNotifications = $false; EnableExternalSenderAdminNotifications = $false }
            Compare = @{ FileTypeAction = 'FileTypeAction'; QuarantineTag = 'QuarantineTag' }
        }
        SafeAttachmentPolicy = @{
            Fields  = @{ SafeAttachmentAction = 'Block'; QuarantineTag = 'AdminOnlyAccessPolicy' }
            Policy  = [pscustomobject]@{ Name = 'CIPP Default Safe Attachment Policy'; Enable = $true; Action = 'Block'; QuarantineTag = 'AdminOnlyAccessPolicy'; Redirect = $false }
            Compare = @{ SafeAttachmentAction = 'action'; QuarantineTag = 'quarantineTag' }
        }
    }
}

Describe 'Classic Defender policy standards: select values' {
    BeforeEach {
        $script:Calls = [System.Collections.Generic.List[object]]::new()
        $script:Compare = [System.Collections.Generic.List[object]]::new()
        Mock New-ExoRequest {
            $script:Calls.Add([pscustomobject]@{ cmdlet = $cmdlet; cmdParams = $cmdParams })
            if ($cmdlet -like 'Get-*Policy') { $script:Policy }
        }
        Mock Set-CIPPStandardsCompareField { $script:Compare.Add($ExpectedValue) }
    }

    It '<Standard>: treats a matching tenant as compliant with <Shape> settings' -ForEach @(
        @{ Standard = 'MalwareFilterPolicy'; Shape = 'label/value' }
        @{ Standard = 'MalwareFilterPolicy'; Shape = 'plain string' }
        @{ Standard = 'SafeAttachmentPolicy'; Shape = 'label/value' }
        @{ Standard = 'SafeAttachmentPolicy'; Shape = 'plain string' }
    ) {
        $Case = $script:Cases[$Standard]
        $script:Policy = $Case.Policy
        $Settings = [ordered]@{ remediate = $true; report = $true; EnableInternalSenderAdminNotifications = $false; EnableExternalSenderAdminNotifications = $false; Redirect = $false }
        foreach ($Field in $Case.Fields.Keys) {
            $Settings[$Field] = if ($Shape -eq 'plain string') { $Case.Fields[$Field] } else { [pscustomobject]@{ label = 'x'; value = $Case.Fields[$Field] } }
        }
        $Settings = $Settings | ConvertTo-Json -Depth 5 | ConvertFrom-Json

        & "Invoke-CIPPStandard$Standard" -Tenant 'contoso.onmicrosoft.com' -Settings $Settings

        $script:Calls.cmdlet | Should -Not -Contain "Set-$Standard"
        $script:Calls.cmdlet | Should -Not -Contain "New-$Standard"
        foreach ($Field in $Case.Fields.Keys) {
            $script:Compare[0][$Case.Compare[$Field]] | Should -BeExactly $Case.Fields[$Field]
        }
    }

    It '<Standard>: sends plain select values to Exchange when it creates the policy' -ForEach @(
        @{ Standard = 'MalwareFilterPolicy' }
        @{ Standard = 'SafeAttachmentPolicy' }
    ) {
        $Case = $script:Cases[$Standard]
        $script:Policy = $null
        $Settings = [ordered]@{ remediate = $true }
        foreach ($Field in $Case.Fields.Keys) { $Settings[$Field] = [pscustomobject]@{ label = 'x'; value = $Case.Fields[$Field] } }
        $Settings = $Settings | ConvertTo-Json -Depth 5 | ConvertFrom-Json

        & "Invoke-CIPPStandard$Standard" -Tenant 'contoso.onmicrosoft.com' -Settings $Settings

        $Created = $script:Calls.Where({ $_.cmdlet -eq "New-$Standard" })[0]
        $Created | Should -Not -BeNullOrEmpty
        $Created.cmdParams.QuarantineTag | Should -BeExactly 'AdminOnlyAccessPolicy'
        $Sent = if ($Standard -eq 'SafeAttachmentPolicy') { $Created.cmdParams.Action } else { $Created.cmdParams.FileTypeAction }
        $Sent | Should -BeOfType [string]
    }
}
