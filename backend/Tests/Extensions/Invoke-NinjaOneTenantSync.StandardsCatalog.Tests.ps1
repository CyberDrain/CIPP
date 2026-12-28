# The sync is one long function, so only the statement that loads the standards catalog is run.
BeforeAll {
    $RepoRoot = Split-Path -Parent (Split-Path -Parent (Split-Path -Parent $PSCommandPath))
    $Path = Join-Path $RepoRoot 'Modules/CippExtensions/Public/NinjaOne/Invoke-NinjaOneTenantSync.ps1'
    $Ast = [System.Management.Automation.Language.Parser]::ParseFile($Path, [ref]$null, [ref]$null)
    $script:Loads = @($Ast.FindAll({ param($Node)
                $Node -is [System.Management.Automation.Language.AssignmentStatementAst] -and $Node.Left.Extent.Text -eq '$StandardsDefinitions'
            }, $true))
    $script:OriginalRoot = $env:CIPPRootPath
    $env:CIPPRootPath = $RepoRoot
}

AfterAll { $env:CIPPRootPath = $script:OriginalRoot }

Describe 'Invoke-NinjaOneTenantSync standards catalog' {
    It 'loads the catalog shipped with this build, without a web request' {
        Mock Invoke-RestMethod { throw 'the catalog should not be downloaded' }
        $script:Loads.Count | Should -Be 1
        . ([scriptblock]::Create($script:Loads[0].Extent.Text))
        ($StandardsDefinitions | Where-Object { $_.name -eq 'standards.MailContacts' }).label | Should -Not -BeNullOrEmpty
        Should -Invoke Invoke-RestMethod -Times 0
    }
}
