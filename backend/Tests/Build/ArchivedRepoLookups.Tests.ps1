Describe 'Archived repositories' {
    It 'no function reads from the archived KelvinTegelaar CIPP repos, which no longer get releases' {
        $Modules = [System.IO.Path]::GetFullPath("$PSScriptRoot/../../Modules")
        $Hits = foreach ($File in [System.IO.Directory]::EnumerateFiles($Modules, '*.ps1', 'AllDirectories')) {
            if ([System.IO.File]::ReadAllText($File) -match 'KelvinTegelaar/CIPP(-API)?/') { $File }
        }
        $Hits | Should -BeNullOrEmpty
    }
}
