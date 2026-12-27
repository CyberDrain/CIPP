function Invoke-CippTestE8_AppCtrl_04 {
    <#
    .SYNOPSIS
    ACSC Essential Eight (Application Control, ML2) - Microsoft vulnerable driver blocklist is deployed
    .DESCRIPTION
    The blocklist is on by default from Windows 11 22H2 but users can turn it off; memory integrity (HVCI) enforces it.
    Checks that memory integrity is enabled, with or without UEFI lock, by an assigned Settings Catalog policy.
    #>
    param($Tenant)
    Test-E8IntuneSetting -Tenant $Tenant -TestId 'E8_AppCtrl_04' -Name 'Microsoft vulnerable driver blocklist is deployed' `
        -Requirements @{ Label = 'Memory integrity (Hypervisor Enforced Code Integrity), which turns on the blocklist'; SettingId = '_hypervisorenforcedcodeintegrity$'; Value = '_[12]$' } `
        -NotFoundMarkdown 'If memory integrity or a WDAC driver block policy is deployed another way, verify it there.' `
        -Risk 'High' -UserImpact 'Low' -ImplementationEffort 'Low' -Category 'E8 ML2 - Application Control'
}
