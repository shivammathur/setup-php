function Install-LegacyOpenSSL
{
    <#
    .Synopsis
    Downloads the OpenSSL libraries required by older PHP builds.

    .Parameter Context
    The Windows PHP setup context returned by New-PhpContext.
    #>
    [OutputType()]
    param (
        $Context
    )
    $legacy = $Context.Config.legacyOpenSSL
    foreach ($file in $legacy.files) {
        Get-File -Url "$($Context.Builder)/releases/download/$($legacy.release)/$file" -OutFile "$($Context.PhpDir)\$file"
    }
}
