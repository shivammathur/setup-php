function Get-ExtensionInfo
{
    <#
    .Synopsis
    Checks a single extension DLL against the installed PHP build.

    .Parameter Path
    The path to the DLL.

    .Parameter Extension
    The expected extension name or handle.

    .Outputs
    PhpManager metadata for a compatible DLL.
    #>
    [OutputType([psobject])]
    param (
        [string]$Path,
        [string]$Extension
    )
    try {
        $info = Get-PhpExtension -Path $Path -ErrorAction Stop
    } catch {
        Write-Verbose "Cannot inspect ${Path}: $_"
        return
    }
    if ($info.Handle -ne $Extension -and $info.Name -ne $Extension) {
        return
    }
    if ($info.Architecture -ne $installed.Architecture) {
        return
    }
    if ($info.ApiVersion -and $info.ApiVersion -ne $installed.ApiVersion) {
        return
    }
    if ($null -ne $info.ThreadSafe -and $info.ThreadSafe -ne $installed.ThreadSafe) {
        return
    }
    return $info
}
