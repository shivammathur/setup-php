function Install-PhpNightly
{
    <#
    .Synopsis
    Installs the requested nightly PHP build.

    .Parameter Context
    The Windows PHP setup context returned by New-PhpContext.

    .Outputs
    The commit identifier for the setup log, when available.
    #>
    [OutputType([string])]
    param (
        $Context
    )
    $php_dir = $Context.PhpDir
    $url = "$($Context.Builder)/releases/latest/download/Get-PhpNightly.ps1"
    Get-File -Url $url -FallbackUrl $Context.Config.nightlyFallback -OutFile "$php_dir\Get-PhpNightly.ps1" > $null 2>&1
    & "$php_dir\Get-PhpNightly.ps1" -Architecture $Context.Architecture -ThreadSafe $Context.ThreadSafe -Path $php_dir -Version $Context.Version > $null 2>&1
    if (Test-Path $php_dir\COMMIT) {
        return " ($( Get-Content $php_dir\COMMIT ))"
    }
}
