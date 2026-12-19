function Stop-PhpDownloads
{
    <#
    .Synopsis
    Disposes of the download client and clears pending requests from the setup context.

    .Parameter Context
    The Windows PHP setup context returned by New-PhpContext.
    #>
    [OutputType()]
    param (
        $Context
    )
    if ($Context.Downloads) {
        $Context.Downloads.Client.Dispose()
        $Context.Downloads = $null
    }
}
