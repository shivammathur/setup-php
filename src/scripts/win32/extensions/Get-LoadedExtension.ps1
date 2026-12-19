function Get-LoadedExtension
{
    <#
    .Synopsis
    Checks which of the requested PHP and Zend modules are loaded.

    .Parameter Name
    The module names to check.

    .Parameter NoIni
    Ignore INI files to check for built-in modules.

    .Outputs
    The requested names that PHP reports as loaded.
    #>
    [OutputType([string])]
    param (
        [Parameter(Mandatory = $true)]
        [string[]]$Name,
        [switch]$NoIni
    )
    $check = 'foreach (array_slice($argv, 2) as $name) {
        if (extension_loaded($name) || extension_loaded($argv[1] . $name)) echo $name, PHP_EOL;
    }'
    $options = @()
    if ($NoIni) {
        $options += '-n'
    }
    $loaded = & "$php_dir\php.exe" @options -r $check -- 'Zend ' @Name 2>$null
    if ($LASTEXITCODE -ne 0) {
        throw 'Could not query loaded PHP extensions'
    }
    $loaded | Where-Object { $_ -in $Name }
}
