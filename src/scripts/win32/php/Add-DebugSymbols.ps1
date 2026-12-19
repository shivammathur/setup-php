function Add-DebugSymbols
{
    <#
    .Synopsis
    Installs the debug symbols for the selected PHP build.

    .Parameter Context
    The Windows PHP setup context returned by New-PhpContext.
    #>
    [OutputType()]
    param (
        $Context
    )
    $php_dir = $Context.PhpDir
    $stability = if ($Context.Nightly) {
        'dev'
    } else {
        'stable'
    }
    if ($null -eq $Context.Manifest) {
        $Context.Manifest = Get-PhpReleaseManifest $Context
    }
    $asset = Get-PhpReleaseAsset -Context $Context -Type debug -Stability $stability
    $url = "$($Context.Builder)/releases/download/php$($Context.Version)/$asset"
    Get-File -Url $url -FallbackUrl "$($Context.Config.phpWindows)/releases/archives/$asset" -OutFile "$php_dir\$asset"
    Expand-Archive -Path $php_dir\$asset -DestinationPath $php_dir -Force
    Get-ChildItem -Path $php_dir -Filter php_*.pdb | Move-Item -Destination $Context.ExtDir
}
