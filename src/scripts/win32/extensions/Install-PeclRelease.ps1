function Install-PeclRelease
{
    <#
    .Synopsis
    Installs the newest compatible PECL release for an unpinned extension.

    .Parameter Extension
    The requested package name.

    .Parameter MinimumStability
    The least stable release channel to consider.

    .Outputs
    False to defer special download sources, aliases and bundles to PhpManager.
    #>
    [OutputType([bool])]
    param (
        [string]$Extension,
        [string]$MinimumStability
    )
    # Let PhpManager use its package-specific resolver when one exists.
    $manager = Get-Module PhpManager
    if (-not $manager -or $manager.ExportedFunctions.ContainsKey("Get-${Extension}Extension")) {
        return $false
    }
    try {
        $releases = Get-PeclPackageVersion -Handle $Extension -MinimumStability $MinimumStability
        if (-not $releases) {
            return $false
        }
        foreach ($release in $releases) {
            $url = Get-PeclArchiveUrl $Extension $release $installed $MinimumStability
            if ($url) {
                $archive, $cached = Get-FileFromUrlOrCache -Url $url
                break
            }
        }
    } catch {
        Write-Verbose "Could not resolve $Extension directly from PECL: $_"
        return $false
    }
    if (-not $url) {
        throw "No compatible Windows DLL found for $Extension"
    }
    try {
        return Install-ExtensionArchive $Extension $archive
    } catch {
        # Do not reuse a corrupt download on a subsequent run.
        $cached = $false
        throw
    } finally {
        if (-not $cached) {
            [IO.File]::Delete($archive)
        }
    }
}
