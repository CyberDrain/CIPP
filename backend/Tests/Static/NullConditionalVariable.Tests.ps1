# `$Var?.Prop` reads a variable named 'Var?' and is always $null; the null-conditional form is `${Var}?.Prop`.

Describe 'Null-conditional member access' {
    It 'braces the variable name' {
        $BackendRoot = Split-Path -Parent (Split-Path -Parent $PSScriptRoot)
        $Offenders = foreach ($File in [System.IO.Directory]::EnumerateFiles((Join-Path $BackendRoot 'Modules'), '*.ps1', 'AllDirectories')) {
            $Content = [System.IO.File]::ReadAllText($File)
            if ($Content -notmatch '\$\w+\?[.\[]') { continue }
            $Ast = [System.Management.Automation.Language.Parser]::ParseInput($Content, [ref]$null, [ref]$null)
            foreach ($Variable in $Ast.FindAll({ $args[0] -is [System.Management.Automation.Language.VariableExpressionAst] -and $args[0].VariablePath.UserPath.EndsWith('?') }, $true)) {
                '{0}:{1} {2}' -f [System.IO.Path]::GetFileName($File), $Variable.Extent.StartLineNumber, $Variable.Extent.Text
            }
        }

        $Offenders | Should -BeNullOrEmpty
    }
}
