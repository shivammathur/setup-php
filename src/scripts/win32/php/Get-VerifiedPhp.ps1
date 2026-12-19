function Get-VerifiedPhp
{
    <#
    .Synopsis
    Verifies the installed PHP series, architecture and thread safety.

    .Parameter Context
    The Windows PHP setup context returned by New-PhpContext.

    .Outputs
    The verified installation reported by PhpManager.
    #>
    [OutputType([psobject])]
    param (
        $Context
    )
    $php = Get-Php -Path $Context.PhpDir
    if (-not $php -or $php.MajorMinorVersion -ne $Context.Version -or
        $php.ThreadSafe -ne $Context.ThreadSafe -or $php.Architecture -ne $Context.Architecture) {
        throw "Could not setup PHP $($Context.Version) $($Context.Architecture) with the requested thread safety"
    }
    return $php
}
