function Invoke-CippTestE8_PatchApp_01 {
    <#
    .SYNOPSIS
    ACSC Essential Eight (Patch Applications, ML1) - Microsoft 365 Apps use automatic updates
    #>
    param($Tenant)
    Test-E8IntuneSetting -Tenant $Tenant -TestId 'E8_PatchApp_01' -Name 'Office and supported applications use automatic updates' `
        -Requirements @{ Label = 'Microsoft 365 Apps: Enable Automatic Updates (browsers and PDF readers are not checked)'; SettingId = '~l_microsoftofficemachine~l_updates_l_enableautomaticupdates$'; Value = '_1$' } `
        -NotFoundMarkdown 'Microsoft 365 Apps update automatically unless this is turned off; if updates are managed through the Microsoft 365 Apps admin center or Group Policy, verify them there.' `
        -Risk 'High' -UserImpact 'Low' -ImplementationEffort 'Low' -Category 'E8 ML1 - Patch Applications'
}
