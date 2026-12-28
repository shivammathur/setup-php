function Get-File
{
    <#
    .Synopsis
    Downloads a resource, reusing a prefetched response when available.

    .Parameter Url
    The primary download URL.

    .Parameter FallbackUrl
    The URL to try if all primary attempts fail.

    .Parameter OutFile
    The destination file.

    .Parameter Retries
    The maximum number of attempts at the primary URL.

    .Parameter TimeoutSec
    The timeout in seconds for each request.

    .Parameter Download
    A pending download of the resource as a byte array.

    .Parameter RetryDelaySec
    Seconds to wait between attempts at the primary URL. Defaults to zero.

    .Outputs
    The web response when no output file is specified.
    #>
    [OutputType([object])]
    param (
        [string]$Url,
        [string]$FallbackUrl,
        [string]$OutFile = '',
        [int]$Retries = 3,
        [int]$TimeoutSec = 0,
        $Download,
        [int]$RetryDelaySec = 0
    )
    if ($Download) {
        try {
            [IO.File]::WriteAllBytes($OutFile, $Download.GetAwaiter().GetResult())
            return
        } catch {
            Write-Verbose "Prefetch failed, retrying $Url"
        }
    }

    for ($i = 0; $i -lt $Retries; $i++) {
        if ($i -gt 0 -and $RetryDelaySec -gt 0) {
            Start-Sleep -Seconds $RetryDelaySec
        }
        try {
            if ($OutFile -ne '') {
                Invoke-WebRequest -Uri $Url -OutFile $OutFile -TimeoutSec $TimeoutSec
            } else {
                Invoke-WebRequest -Uri $Url -TimeoutSec $TimeoutSec
            }
            break
        } catch {
            if ($i -eq ($Retries - 1)) {
                if ($FallbackUrl) {
                    try {
                        if ($OutFile -ne '') {
                            Invoke-WebRequest -Uri $FallbackUrl -OutFile $OutFile -TimeoutSec $TimeoutSec
                        } else {
                            Invoke-WebRequest -Uri $FallbackUrl -TimeoutSec $TimeoutSec
                        }
                    } catch {
                        throw "Failed to download the assets from $Url and $FallbackUrl"
                    }
                } else {
                    throw "Failed to download the assets from $Url"
                }
            }
        }
    }
}
