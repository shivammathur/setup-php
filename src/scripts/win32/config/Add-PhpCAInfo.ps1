function Add-PhpCAInfo
{
    <#
    .Synopsis
    Updates the PHP certificate bundle through PhpManager.

    .Description
    If the cURL download fails, use certificates from the current user's certificate store.
    #>
    [OutputType()]
    param (
    )
    try {
        Update-PhpCAInfo -Path $php_dir -Source Curl
    } catch {
        Add-Log $cross PHP "Could not fetch CA certificate bundle from Curl"
        Update-PhpCAInfo -Path $php_dir -Source CurrentUser
    }
}
