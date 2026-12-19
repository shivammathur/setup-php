function Install-PhpManager
{
    <#
    .Synopsis
    Installs and loads PhpManager from the tools directory or the PowerShell Gallery.

    .Parameter Context
    The Windows PHP setup context returned by New-PhpContext.
    #>
    [OutputType()]
    param (
        $Context
    )
    Install-PSPackage PhpManager PhpManager\PhpManager $Context.Config.phpManager Get-Php -Download $Context.Downloads.PhpManager
}
