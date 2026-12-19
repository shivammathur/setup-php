function Initialize-PSProfile
{
    <#
    .Synopsis
    Resets the setup profile and loads it from the user's PowerShell profile.

    .Parameter Path
    The setup profile to initialize.
    #>
    [OutputType()]
    param (
        [string]$Path
    )
    if (-not(Test-Path -LiteralPath $profile)) {
        New-Item -Path $profile -ItemType "file" -Force > $null 2>&1
    }
    Set-Content $Path -Value ''
    Add-ToProfile $profile ([regex]::Escape($Path)) ". '$($Path.Replace("'", "''"))'"
}
