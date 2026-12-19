function Add-EnvPATH
{
    <#
    .Synopsis
    Imports environment variable assignments from a file.

    .Parameter EnvPATH
    The file containing one assignment per line.
    #>
    [OutputType()]
    param (
        [string]$EnvPATH
    )
    if (-not(Test-Path $EnvPATH)) {
        return
    }
    $env_file = $env:GITHUB_ENV
    $env_data = Get-Content -Path $EnvPATH
    if (-not($env:GITHUB_ENV)) {
        $env_file = $current_profile
        $env_data = $env_data | ForEach-Object { '$env:' + $_ }
    }
    $env_data | Add-Content -Path $env_file -Encoding utf8
}
