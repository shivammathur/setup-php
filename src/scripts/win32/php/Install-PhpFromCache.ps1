function Install-PhpFromCache
{
    <#
    .Synopsis
    Installs PHP from a mirrored release archive.

    .Parameter Context
    The Windows PHP setup context returned by New-PhpContext.

    .Parameter Update
    Apply a patch to the existing installation and preserve its configuration.
    #>
    [OutputType()]
    param (
        $Context,
        [switch]$Update
    )
    $php_dir = $Context.PhpDir
    $downloads = $Context.Downloads
    if ($null -eq $Context.Manifest) {
        $Context.Manifest = Get-PhpReleaseManifest $Context
    }
    $asset = Get-PhpReleaseAsset -Context $Context -Type php
    $url = "$($Context.Builder)/releases/download/php$($Context.Version)/$asset"
    $archive = Join-Path $php_dir $asset
    if ($downloads -and -not $downloads.Archive) {
        Start-PhpArchive $Context
    }
    Get-File -Url $url -FallbackUrl "$($Context.Config.phpWindows)/releases/archives/$asset" -OutFile $archive -Download $downloads.Archive
    if (-not $Update) {
        Set-PhpDownloadCache -Path $php_dir CurrentUser
    }
    if ($downloads) {
        try {
            Install-PhpArchive $Context $archive $Context.Manifest.stable.version -Update:$Update
            return
        } catch {
            if ($Update) {
                throw
            }
            # PhpManager can install a missing VC runtime using the same cached archive.
            Write-Verbose "Falling back to PhpManager: $_"
        }
    }
    $php_manager = Get-Module PhpManager
    & $php_manager {
        param (
            $url,
            $path
        )
        $php_version = Get-PhpVersionFromUrl -Url $url -ReleaseState Release
        Install-PhpFromUrl -Url $url -Path $path -PhpVersion $php_version -InstallVCRedist $true
    } $url $php_dir
}
