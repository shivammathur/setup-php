function Install-PhpBuild
{
    <#
    .Synopsis
    Installs the requested PHP build with PhpManager as a fallback.

    .Parameter Context
    The Windows PHP setup context returned by New-PhpContext.
    #>
    [OutputType()]
    param (
        $Context
    )
    try {
        Install-PhpFromCache $Context
    } catch {
        Write-Verbose "Falling back to Install-Php: $_"
        Install-Php -Version $Context.Version -Architecture $Context.Architecture -ThreadSafe $Context.ThreadSafe -InstallVC -Path $Context.PhpDir -TimeZone UTC -InitialPhpIni production -Force
    }
}
