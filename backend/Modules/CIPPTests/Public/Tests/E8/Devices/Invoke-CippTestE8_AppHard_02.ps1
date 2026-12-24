function Invoke-CippTestE8_AppHard_02 {
    <#
    .SYNOPSIS
    ACSC Essential Eight (User Application Hardening, ML1) - Internet Explorer 11 is disabled or removed (ISM-1666)
    #>
    param($Tenant)
    Test-E8IntuneSetting -Tenant $Tenant -TestId 'E8_AppHard_02' -Name 'Internet Explorer 11 is disabled or removed (ISM-1666)' `
        -Requirements @{ Label = 'Disable Internet Explorer 11 as a standalone browser'; SettingId = '_internetexplorer_disableinternetexplorerapp(_v2)?$'; Value = '_1$' } `
        -Risk 'High' -UserImpact 'Low' -ImplementationEffort 'Low' -Category 'E8 ML1 - User Application Hardening'
}
