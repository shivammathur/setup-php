function Remove-StaleExtensionDll
{
    <#
    .Synopsis
    Removes obsolete optional DLLs from the managed directory when PHP provides the module itself.

    .Parameter Context
    The Windows PHP setup context returned by New-PhpContext.
    #>
    [OutputType()]
    param (
        $Context
    )
    if ($Context.ExtDir -ne (Join-Path $Context.PhpDir 'ext')) {
        return
    }
    foreach ($name in $Context.Config.optionalExtensions) {
        $path = Join-Path $Context.ExtDir "php_$name.dll"
        if ([IO.File]::Exists($path) -and (Get-LoadedExtension $name -NoIni)) {
            Remove-Item -LiteralPath $path -Force
        }
    }
}
