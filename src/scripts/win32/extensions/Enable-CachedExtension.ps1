function Enable-CachedExtension
{
    <#
    .Synopsis
    Checks and activates a cached extension DLL.

    .Parameter Extension
    The requested extension name.

    .Parameter Requested
    The requested numeric version or version prefix.

    .Parameter Stability
    The requested release channel.

    .Parameter Cache
    The cached DLL to try.

    .Parameter Dll
    The target DLL path in the extension directory.

    .Parameter Backup
    The previous DLL to restore if activation fails.

    .Outputs
    True if PHP loaded the cached extension.
    #>
    [OutputType([bool])]
    param (
        $Extension,
        $Requested,
        $Stability,
        $Cache,
        $Dll,
        $Backup
    )
    Copy-Item -LiteralPath $Cache -Destination $Dll -Force -ErrorAction Stop
    try {
        $candidate = Get-ExtensionInfo $Dll $Extension
        if (-not $candidate -or -not (Test-ExtensionVersion $candidate.Version $Requested $Stability)) {
            throw 'Incompatible cached DLL'
        }
        Enable-Extension $Extension -Info $candidate
        return $true
    } catch {
        Write-Verbose "Could not enable cached ${Extension}: $_"
        if ($Backup) {
            Copy-Item -LiteralPath $Backup -Destination $Dll -Force -ErrorAction Stop
        } else {
            Remove-Item -LiteralPath $Dll -Force -ErrorAction Stop
        }
        return $false
    }
}
