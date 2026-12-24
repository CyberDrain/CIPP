function Invoke-CippTestE8_Macro_07 {
    <#
    .SYNOPSIS
    ACSC Essential Eight (Configure Office Macros, ML3) - Macros are scanned by anti-virus software
    #>
    param($Tenant)
    Test-E8IntuneSetting -Tenant $Tenant -TestId 'E8_Macro_07' -Name 'Macros are scanned by anti-virus software' `
        -Requirements @(
            @{ Label = 'Macro Runtime Scan Scope'; SettingId = '~l_securitysettings_l_macroruntimescanscope$'; Value = '_1$' }
            @{ Label = 'Macro Runtime Scan Scope: Enable for all documents'; SettingId = '~l_securitysettings_l_macroruntimescanscope_l_macroruntimescanscopeenum$'; Value = '_2$' }
        ) `
        -NotFoundMarkdown 'Office scans macros of low trust documents by default; if scanning of all documents is set through the Office cloud policy service or Group Policy, verify it there.' `
        -Risk 'High' -UserImpact 'Low' -ImplementationEffort 'Low' -Category 'E8 ML3 - Configure Office Macros'
}
