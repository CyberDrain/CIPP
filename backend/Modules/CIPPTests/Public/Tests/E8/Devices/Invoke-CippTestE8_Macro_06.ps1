function Invoke-CippTestE8_Macro_06 {
    <#
    .SYNOPSIS
    ACSC Essential Eight (Configure Office Macros, ML2) - Macros from the internet are blocked
    #>
    param($Tenant)
    $Requirements = foreach ($App in @(
            @{ Label = 'Word'; Prefix = 'word16v2' }
            @{ Label = 'Excel'; Prefix = 'excel16v2' }
            @{ Label = 'PowerPoint'; Prefix = 'ppt16v2' }
        )) {
        @{ Label = "Block macros from running in Office files from the Internet ($($App.Label))"; SettingId = "_$($App.Prefix)~policy~.*~l_trustcenter_l_blockmacroexecutionfrominternet$"; Value = '_1$' }
    }
    Test-E8IntuneSetting -Tenant $Tenant -TestId 'E8_Macro_06' -Name 'Macros from the internet are blocked' -Requirements $Requirements `
        -NotFoundMarkdown 'If this is set through the Office cloud policy service or Group Policy, verify it there.' `
        -Risk 'High' -UserImpact 'Medium' -ImplementationEffort 'Low' -Category 'E8 ML2 - Configure Office Macros'
}
