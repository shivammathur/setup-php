function Get-PhpBuildInfo
{
    <#
    .Synopsis
    Probes the PHP executable with INI loading disabled.

    .Parameter Context
    The Windows PHP setup context returned by New-PhpContext.

    .Parameter Path
    The directory containing the PHP executable.

    .Outputs
    The PHP version, architecture and thread safety for a recognized build.
    #>
    [OutputType([hashtable])]
    param (
        $Context,
        [string]$Path = $Context.PhpDir
    )
    $probe = 'echo PHP_VERSION, " ", PHP_INT_SIZE * 8, " ", (int) PHP_ZTS;'
    $result = & "$Path\php.exe" -n -r $probe 2>$null
    if ($LASTEXITCODE -ne 0 -or $result -isnot [string] -or
        $result -notmatch '^(?<full>(?<series>\d+\.\d+)\.\d+) (?<bits>\d+) (?<zts>[01])$') {
        return
    }

    $architecture = $Context.Config.architectures.($Matches.bits)
    if (-not $architecture) {
        return
    }
    return @{
        FullVersion = $Matches.full
        MajorMinorVersion = $Matches.series
        Architecture = $architecture
        ThreadSafe = [bool][int]$Matches.zts
    }
}
