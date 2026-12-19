function Get-LoadedExtensionVersion
{
    <#
    .Synopsis
    Queries PHP for the version of a single loaded extension.

    .Parameter Name
    The name of the module to query.

    .Outputs
    The version if PHP reports one.
    #>
    [OutputType([string])]
    param (
        [string]$Name
    )
    $check = 'echo phpversion($argv[1]);'
    $result = & "$php_dir\php.exe" -r $check -- $Name 2>$null
    if ($LASTEXITCODE -ne 0) {
        throw "Could not query the loaded version of $Name"
    }
    $result | Select-Object -Last 1
}
