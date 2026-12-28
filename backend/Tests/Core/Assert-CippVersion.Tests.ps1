BeforeAll {
    $RepoRoot = Split-Path -Parent (Split-Path -Parent (Split-Path -Parent $PSCommandPath))
    function Invoke-CIPPRestMethod { param($Uri) }
    . (Join-Path $RepoRoot 'Modules/CIPPCore/Public/Assert-CippVersion.ps1')
}

Describe 'Assert-CippVersion' {
    BeforeEach {
        $script:OriginalNG = $env:CIPPNG
        $script:OriginalVersion = $env:APP_VERSION
        $env:CIPPNG = 'true'
        # The archived KelvinTegelaar repos still answer, with the last version they were synced to.
        Mock Invoke-CIPPRestMethod { "11.6.0`n" }
        Mock Invoke-CIPPRestMethod { "11.7.0`n" } -ParameterFilter { $Uri -like '*/CyberDrain/CIPP/main/*' }
    }
    AfterEach { $env:CIPPNG = $script:OriginalNG; $env:APP_VERSION = $script:OriginalVersion }

    It 'reports the frontend and the API as out of date when a newer release is out' {
        $env:APP_VERSION = '11.6.0'
        $Version = Assert-CippVersion -CIPPVersion '11.6.0'
        $Version.RemoteCIPPVersion | Should -Be '11.7.0'
        $Version.RemoteCIPPAPIVersion | Should -Be '11.7.0'
        $Version.OutOfDateCIPP | Should -BeTrue
        $Version.OutOfDateCIPPAPI | Should -BeTrue
    }

    It 'judges the API on its own version when only the frontend is current' {
        $env:APP_VERSION = '11.6.0'
        $Version = Assert-CippVersion -CIPPVersion '11.7.0'
        $Version.OutOfDateCIPP | Should -BeFalse
        $Version.OutOfDateCIPPAPI | Should -BeTrue
    }

    It 'reports nothing out of date on the latest release' {
        $env:APP_VERSION = '11.7.0'
        $Version = Assert-CippVersion
        $Version.RemoteCIPPAPIVersion | Should -Be '11.7.0'
        $Version.OutOfDateCIPP | Should -BeFalse
        $Version.OutOfDateCIPPAPI | Should -BeFalse
    }
}
