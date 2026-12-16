# Pester tests for Protect-CIPPResultPassword: passwords carried as copyField or an envelope's Password
# never reach a saved copy, and reach a notification only where the password settings allow.

BeforeAll {
    $RepoRoot = Split-Path -Parent (Split-Path -Parent (Split-Path -Parent $PSCommandPath))
    . (Get-ChildItem -Path (Join-Path $RepoRoot 'Modules') -Recurse -Filter 'Protect-CIPPResultPassword.ps1' -File | Select-Object -First 1 -ExpandProperty FullName)
}

Describe 'Protect-CIPPResultPassword' {
    BeforeAll {
        $script:Reset = @([pscustomobject]@{ resultText = 'Successfully reset the password. The new password is Hunter&2-Hunter2'; copyField = 'Hunter&2-Hunter2'; state = 'success' })
        $script:Link = @([pscustomobject]@{ resultText = 'Successfully reset the password. The new password is https://pwpush.example/p/abc'; copyField = 'https://pwpush.example/p/abc'; state = 'success' })
    }

    It 'removes a password from a saved copy' {
        $Saved = Protect-CIPPResultPassword -Results $script:Reset -Text (@{ Results = $script:Reset[0].resultText } | ConvertTo-Json -Compress)

        $Saved | Should -Not -BeLike '*Hunter*'
        $Saved | Should -BeLike '*The new password is (hidden)*'
    }

    It 'removes a new user password from a result envelope, including its JSON-escaped form' {
        $Raw = @{
            Results  = @('Created New User.', [pscustomobject]@{ resultText = 'Password: Abc"d\ef'; copyField = 'Abc"d\ef' })
            Password = 'Abc"d\ef'
        }

        $Saved = Protect-CIPPResultPassword -Results $Raw -Text ($Raw | ConvertTo-Json -Compress -Depth 5)

        $Saved | Should -Not -BeLike '*Abc*'
        $Saved | Should -BeLike '*Created New User.*'
    }

    It 'removes the HTML-encoded password from an email body' {
        $Html = "<td>The new password is $([System.Web.HttpUtility]::HtmlEncode('Hunter&2-Hunter2'))</td>"

        Protect-CIPPResultPassword -Results $script:Reset -Text $Html | Should -Be '<td>The new password is (hidden)</td>'
    }

    It 'keeps the password for a destination the settings allow' {
        Protect-CIPPResultPassword -Results $script:Reset -Text $script:Reset[0].resultText -Allow $true | Should -BeLike '*Hunter&2-Hunter2'
    }

    It 'keeps only Password Push links when the settings say links only' {
        Protect-CIPPResultPassword -Results $script:Reset -Text $script:Reset[0].resultText -Allow $true -LinksOnly $true | Should -BeLike '*(hidden)'
        Protect-CIPPResultPassword -Results $script:Link -Text $script:Link[0].resultText -Allow $true -LinksOnly $true | Should -BeLike '*https://pwpush.example/p/abc'
    }

    It 'removes a link from a destination the settings do not allow' {
        Protect-CIPPResultPassword -Results $script:Link -Text $script:Link[0].resultText | Should -BeLike '*(hidden)'
    }

    It 'leaves results without a password alone' {
        Protect-CIPPResultPassword -Results @('Disabled sign-in', 'Removed licences') -Text 'Disabled sign-in' | Should -Be 'Disabled sign-in'
    }
}
