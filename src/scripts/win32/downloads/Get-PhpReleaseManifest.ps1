function Get-PhpReleaseManifest
{
    <#
    .Synopsis
    Reads the release manifest from a prefetched response or the PHP mirror.

    .Parameter Context
    The Windows PHP setup context returned by New-PhpContext.

    .Parameter Download
    A pending request for the manifest.

    .Outputs
    The release manifest for the requested PHP series.
    #>
    [OutputType([psobject])]
    param (
        $Context,
        $Download
    )
    if ($Download) {
        return $Download.GetAwaiter().GetResult() | ConvertFrom-Json -ErrorAction Stop
    }
    return Invoke-RestMethod "$($Context.Builder)/releases/download/php$($Context.Version)/manifest.json" -ErrorAction Stop
}
