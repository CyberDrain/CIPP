function Invoke-CippTestE8_Backup_03 {
    <#
    .SYNOPSIS
    ACSC Essential Eight (Regular Backups, ML1) - OneDrive Known Folder Move (KFM) is enforced
    #>
    param($Tenant)
    Test-E8IntuneSetting -Tenant $Tenant -TestId 'E8_Backup_03' -TestType 'Identity' -Name 'OneDrive Known Folder Move (KFM) is enforced' `
        -Requirements @{ Label = 'Silently move Windows known folders to OneDrive'; SettingId = 'onedrivengsc_kfmoptinnowizard$'; Value = '_1$' } `
        -Risk 'Medium' -UserImpact 'Low' -ImplementationEffort 'Low' -Category 'E8 ML1 - Regular Backups'
}
