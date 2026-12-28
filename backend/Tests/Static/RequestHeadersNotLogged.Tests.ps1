# Request headers carry the caller's identity (x-ms-client-principal) and, for API clients, the bearer token.
# Serialising or logging the whole request or its headers writes them to the container log in clear.

BeforeAll {
    $BackendRoot = Split-Path -Parent (Split-Path -Parent (Split-Path -Parent $PSCommandPath))
    $ModulesRoot = Join-Path $BackendRoot 'Modules'
    $EntrypointRoot = Join-Path $ModulesRoot 'CIPPHTTP/Public/Entrypoints/HTTP Functions'

    $Whole = '\$(Headers|Request\.Headers)'
    $HeaderPattern = [regex]::new("(?i)$Whole\s*\|\s*(ConvertTo-Json|Out-String)|(ConvertTo-Json[^|]*-InputObject|-LogData|ToJson\()\s*\(?$Whole(?![.\w\[]|\s*\|)|Write-(Information|Host|Verbose|Warning|Debug|Output)\s+\(?\s*$Whole\s*\)?\s*$")
    # $Request is only the HTTP request inside entrypoints; helpers reuse the name for request bodies.
    $RequestPattern = [regex]::new('(?i)\$Request\s*\|\s*(ConvertTo-Json|Out-String)|(ConvertTo-Json[^|]*-InputObject|-LogData|ToJson\()\s*\(?\$Request(?![.\w\[]|\s*\|)|Write-(Information|Host|Verbose|Warning|Debug|Output)\s+\(?\s*\$Request\s*\)?\s*$')

    $script:Offenders = @(
        foreach ($File in Get-ChildItem -Path $ModulesRoot -Filter '*.ps1' -Recurse -File) {
            $IsEntrypoint = $File.FullName.StartsWith($EntrypointRoot, [System.StringComparison]::OrdinalIgnoreCase)
            $LineNumber = 0
            foreach ($Line in [System.IO.File]::ReadLines($File.FullName)) {
                $LineNumber++
                if ($Line.TrimStart().StartsWith('#')) { continue }
                if ($HeaderPattern.IsMatch($Line) -or ($IsEntrypoint -and $RequestPattern.IsMatch($Line))) {
                    '{0}:{1}: {2}' -f $File.FullName.Substring($ModulesRoot.Length + 1), $LineNumber, $Line.Trim()
                }
            }
        }
    )
}

Describe 'Request headers are never logged or serialised whole' {
    It 'no module serialises or logs the whole request or its headers' {
        $script:Offenders | Should -BeNullOrEmpty -Because 'log the fields you need, not the request or its headers'
    }
}
