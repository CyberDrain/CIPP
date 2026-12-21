BeforeAll {
    $BackendRoot = Split-Path -Parent (Split-Path -Parent (Split-Path -Parent $PSCommandPath))
    . (Join-Path $BackendRoot 'Modules/CIPPCore/Public/AccountMonitor/Get-CIPPAccountMonitorClient.ps1')
}

Describe 'Get-CIPPAccountMonitorClient' {
    It 'names <OS> / <Browser> / <UserAgent> as <Expect>' -ForEach @(
        @{ OS = 'Windows10'; Browser = 'Edge'; UserAgent = 'Mozilla/5.0 (Windows NT 10.0)'; Expect = 'windows/edge' }
        @{ OS = 'Windows 10'; Browser = 'Edge 143.0.0'; UserAgent = ''; Expect = 'windows/edge' }
        @{ OS = 'Ios 18.1'; Browser = 'Mobile Safari'; UserAgent = ''; Expect = 'ios/mobilesafari' }
        @{ OS = ''; Browser = 'Other'; UserAgent = 'axios/1.7.2'; Expect = '/axios' }
        @{ OS = ''; Browser = ''; UserAgent = 'python-requests/2.31.0'; Expect = '/python-requests' }
        @{ OS = 'Linux'; Browser = ''; UserAgent = 'BAV2ROPC'; Expect = 'linux/bav2ropc' }
        @{ OS = 'Windows10'; Browser = ''; UserAgent = ''; Expect = '' }
        @{ OS = ''; Browser = ''; UserAgent = ''; Expect = '' }
    ) {
        Get-CIPPAccountMonitorClient -OS $OS -Browser $Browser -UserAgent $UserAgent | Should -Be $Expect
    }
}
