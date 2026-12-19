function Get-InstalledPhp
{
    <#
    .Synopsis
    Detects the installed PHP build, trying an INI-free probe before PhpManager.

    .Parameter Context
    The Windows PHP setup context returned by New-PhpContext.

    .Outputs
    The detected build information, if PHP can run.
    #>
    [OutputType([object])]
    param (
        $Context
    )
    if (-not (Test-Path -LiteralPath "$($Context.PhpDir)\php.exe" -PathType Leaf)) {
        return
    }
    try {
        $build = Get-PhpBuildInfo $Context
        if ($build) {
            return $build
        }
    } catch {
        Write-Verbose "Falling back to PhpManager for build detection: $_"
    }
    try {
        Get-Php -Path $Context.PhpDir -ErrorAction Stop 2>$null 3>$null
    } catch {
        Write-Verbose "Unable to probe the installed PHP build: $_"
    }
}
