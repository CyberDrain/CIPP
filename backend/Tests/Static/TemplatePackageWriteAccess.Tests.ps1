# A template's Package tag decides what a standard deploys, so every request path that stores one checks
# Test-CippTemplateWriteAccess. Clearing the tag (ExecCloneTemplate) is not a write of one.

BeforeAll {
    $BackendRoot = Split-Path -Parent (Split-Path -Parent (Split-Path -Parent $PSCommandPath))
    $EntrypointRoot = Join-Path $BackendRoot 'Modules/CIPPHTTP/Public/Entrypoints/HTTP Functions'
    $TemplatesTable = [regex]::new('(?i)tablename\s+[''"]?templates\b|Set-CIPPIntuneTemplate')
    $PackageWrite = [regex]::new('(?im)(^|[\s{;.])Package\s*=\s*(?!\$null)')

    $script:Writers = @(foreach ($File in (Get-ChildItem -Path $EntrypointRoot -Filter 'Invoke-*.ps1' -File -Recurse)) {
            if ($File.BaseName -like 'Invoke-List*') { continue }
            $Text = [System.IO.File]::ReadAllText($File.FullName)
            if ($TemplatesTable.IsMatch($Text) -and $PackageWrite.IsMatch($Text)) {
                [pscustomobject]@{ Name = $File.BaseName; Checked = $Text -match 'Test-CippTemplateWriteAccess' }
            }
        })
    $script:ImportHelper = [System.IO.File]::ReadAllText((Join-Path $BackendRoot 'Modules/CIPPCore/Public/Tools/Import-CommunityTemplate.ps1'))
}

Describe 'Template package tag writes' {
    It 'finds the entrypoints that store a package tag' {
        $script:Writers.Name | Should -Contain 'Invoke-ExecSetPackageTag'
        $script:Writers.Name | Should -Contain 'Invoke-AddDefenderTemplate'
    }

    It 'checks template write access in every entrypoint that stores a package tag' {
        $Unchecked = @(foreach ($Writer in $script:Writers) { if (-not $Writer.Checked) { $Writer.Name } })
        $Unchecked -join ', ' | Should -BeNullOrEmpty -Because 'a package tag adds the template to what a standard deploys'
    }

    It 'checks template write access when an imported file carries a package tag' {
        $script:ImportHelper | Should -Match '(?s)\$Template\.Package -and.{0,400}Test-CippTemplateWriteAccess'
    }
}
