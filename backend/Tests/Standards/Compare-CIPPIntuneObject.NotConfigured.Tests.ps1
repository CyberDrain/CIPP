# Intune adds postponeRebootUntilAfterDeadlineFor*Updates = 'notConfigured' to update rings that
# never set them, so a template without them reported two differences forever.

BeforeAll {
    $RepoRoot = Split-Path -Parent (Split-Path -Parent (Split-Path -Parent $PSCommandPath))
    . (Join-Path $RepoRoot 'Modules/CIPPCore/Public/Get-CIPPIntuneCompareExclusions.ps1')
    . (Join-Path $RepoRoot 'Modules/CIPPCore/Public/Compare-CIPPIntuneObject.ps1')

    function New-UpdateRing {
        [pscustomobject]@{
            '@odata.type'                      = '#microsoft.graph.windowsUpdateForBusinessConfiguration'
            displayName                        = 'CIPP: Default Update Ring'
            qualityUpdatesDeferralPeriodInDays = 0
            deadlineForQualityUpdatesInDays    = 2
            automaticUpdateMode                = 'autoInstallAtMaintenanceTime'
        }
    }
}

Describe "Compare-CIPPIntuneObject 'notConfigured' on one side" {
    It 'ignores notConfigured properties only the tenant has' {
        $Tenant = New-UpdateRing
        $Tenant | Add-Member -NotePropertyName postponeRebootUntilAfterDeadlineForQualityUpdates -NotePropertyValue 'notConfigured'
        $Tenant | Add-Member -NotePropertyName postponeRebootUntilAfterDeadlineForFeatureUpdates -NotePropertyValue 'notConfigured'

        Compare-CIPPIntuneObject -ReferenceObject (New-UpdateRing) -DifferenceObject $Tenant -CompareType 'Device' | Should -BeNullOrEmpty
    }

    It 'ignores notConfigured properties only the template has' {
        $Template = New-UpdateRing
        $Template | Add-Member -NotePropertyName postponeRebootUntilAfterDeadlineForQualityUpdates -NotePropertyValue 'notConfigured'

        Compare-CIPPIntuneObject -ReferenceObject $Template -DifferenceObject (New-UpdateRing) -CompareType 'Device' | Should -BeNullOrEmpty
    }

    It 'still reports a tenant-only property with a real value' {
        $Tenant = New-UpdateRing
        $Tenant | Add-Member -NotePropertyName postponeRebootUntilAfterDeadlineForQualityUpdates -NotePropertyValue 'enabled'

        $Compare = @(Compare-CIPPIntuneObject -ReferenceObject (New-UpdateRing) -DifferenceObject $Tenant -CompareType 'Device')

        $Compare.Count | Should -Be 1
        $Compare[0].Property | Should -Be 'postponeRebootUntilAfterDeadlineForQualityUpdates'
        $Compare[0].ReceivedValue | Should -Be 'enabled'
    }

    It 'still reports notConfigured against a real value on the other side' {
        $Template = New-UpdateRing
        $Template | Add-Member -NotePropertyName postponeRebootUntilAfterDeadlineForQualityUpdates -NotePropertyValue 'enabled'
        $Tenant = New-UpdateRing
        $Tenant | Add-Member -NotePropertyName postponeRebootUntilAfterDeadlineForQualityUpdates -NotePropertyValue 'notConfigured'

        $Compare = @(Compare-CIPPIntuneObject -ReferenceObject $Template -DifferenceObject $Tenant -CompareType 'Device')

        $Compare.Count | Should -Be 1
        $Compare[0].ExpectedValue | Should -Be 'enabled'
        $Compare[0].ReceivedValue | Should -Be 'notConfigured'
    }
}
