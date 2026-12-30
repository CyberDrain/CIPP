BeforeAll {
    $RepoRoot = Split-Path -Parent (Split-Path -Parent (Split-Path -Parent $PSCommandPath))
    . (Join-Path $RepoRoot 'Modules/CIPPCore/Public/Authentication/Test-IpInRange.ps1')
}

Describe 'Test-IpInRange' {
    It '<IPAddress> in <Range> is <Expected>' -ForEach @(
        @{ IPAddress = '1.2.3.4'; Range = '0.0.0.0/0'; Expected = $true }
        @{ IPAddress = '172.18.0.1'; Range = '0.0.0.0/0'; Expected = $true }
        @{ IPAddress = '200.1.2.3'; Range = '0.0.0.0/0'; Expected = $true }
        @{ IPAddress = '255.255.255.255'; Range = '0.0.0.0/0'; Expected = $true }
        @{ IPAddress = '200.1.2.3'; Range = '128.0.0.0/1'; Expected = $true }
        @{ IPAddress = '1.2.3.4'; Range = '128.0.0.0/1'; Expected = $false }
        @{ IPAddress = '192.168.1.10'; Range = '192.168.1.0/24'; Expected = $true }
        @{ IPAddress = '192.168.2.10'; Range = '192.168.1.0/24'; Expected = $false }
        @{ IPAddress = '192.168.1.1'; Range = '192.168.1.1'; Expected = $true }
        @{ IPAddress = '192.168.1.2'; Range = '192.168.1.1'; Expected = $false }
        @{ IPAddress = '9000::1'; Range = '::/0'; Expected = $true }
        @{ IPAddress = 'fe80::1'; Range = '::/0'; Expected = $true }
        @{ IPAddress = '2001:db8::5'; Range = '2001:db8::/32'; Expected = $true }
        @{ IPAddress = '2001:db9::5'; Range = '2001:db8::/32'; Expected = $false }
        @{ IPAddress = '1.2.3.4'; Range = '::/0'; Expected = $false }
        @{ IPAddress = '1.2.3.4'; Range = 'not-a-range'; Expected = $false }
    ) {
        Test-IpInRange -IPAddress $IPAddress -Range $Range | Should -Be $Expected
    }
}
