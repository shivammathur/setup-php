function Start-PhpCAInfo
{
    <#
    .Synopsis
    Starts downloading the CA bundle and checksum using PhpManager's certificate settings.

    .Parameter Context
    The Windows PHP setup context returned by New-PhpContext.
    #>
    [OutputType()]
    param (
        $Context
    )
    $downloads = $Context.Downloads
    if (-not $downloads) {
        return
    }
    try {
        $source = & (Get-Module PhpManager) {
            @{
                Url = $script:CACERT_PEM_URL
                Checksum = $script:CACERT_CHECKSUM_URL
                Algorithm = $script:CACERT_CHECKSUM_ALGORITHM
            }
        }
        if (-not $source.Url -or -not $source.Checksum -or -not $source.Algorithm) {
            return
        }
        $downloads.CA = @{
            Bundle = $downloads.Client.GetByteArrayAsync($source.Url)
            Checksum = $downloads.Client.GetStringAsync($source.Checksum)
            Algorithm = $source.Algorithm
        }
    } catch {
        Write-Verbose "Could not prefetch CA certificates: $_"
    }
}
