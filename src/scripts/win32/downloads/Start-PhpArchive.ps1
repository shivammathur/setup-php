function Start-PhpArchive
{
    <#
    .Synopsis
    Checks the archive name against the requested build and starts the download.

    .Parameter Context
    The Windows PHP setup context returned by New-PhpContext.
    #>
    [OutputType()]
    param (
        $Context
    )
    $asset = Get-PhpReleaseAsset -Context $Context -Type php
    $release = $Context.Manifest.stable.version
    if ($asset -notmatch '^php-(?<release>\d+\.\d+\.\d+)(?<nts>-nts)?-Win32-v[sc]\d+-(?<arch>x\d+)\.zip$' -or
        $Matches.release -ne $release -or -not $release.StartsWith("$($Context.Version).") -or
        $Matches.arch -ne $Context.Architecture -or [bool]$Matches.nts -eq $Context.ThreadSafe) {
        throw 'Unexpected Windows PHP release'
    }
    $url = "$($Context.Builder)/releases/download/php$($Context.Version)/$asset"
    $Context.Downloads.Archive = $Context.Downloads.Client.GetByteArrayAsync($url)
}
