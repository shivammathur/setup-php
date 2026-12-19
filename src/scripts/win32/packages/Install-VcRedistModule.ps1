function Install-VcRedistModule
{
    <#
    .Synopsis
    Installs the VcRedist PowerShell module if it is missing.

    .Parameter Context
    The Windows PHP setup context returned by New-PhpContext.
    #>
    [OutputType()]
    param (
        $Context
    )
    if (Get-Module -ListAvailable -Name VcRedist) {
        return
    }
    if ($Context.SelfHosted) {
        Install-Module -Name VcRedist -Force
        return
    }
    $vc = $Context.Config.vcRedist
    Install-PSPackage VcRedist "VcRedist-$($vc.version)\VcRedist\VcRedist" "$($vc.repository)/archive/v$($vc.version).zip" Get-VcList
}
