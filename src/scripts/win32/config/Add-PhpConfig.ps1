function Add-PhpConfig
{
    <#
    .Synopsis
    Applies the selected INI template and version-specific PHP settings.

    .Parameter Context
    The Windows PHP setup context returned by New-PhpContext.

    .Parameter CAPath
    The path to the verified CA bundle, if available.

    .Parameter Fresh
    Initialize the INI file for a newly installed PHP build.
    #>
    [OutputType()]
    param (
        $Context,
        [string]$CAPath,
        [switch]$Fresh
    )
    $ini = $Context.Ini
    $php_dir = $Context.PhpDir
    $ext_dir = $Context.ExtDir
    if ($ini -eq 'none') {
        Set-Content -Path $php_dir\php.ini -Value ''
    } else {
        if (-not $Fresh) {
            $current = Get-Content -Path $php_dir\php.ini-current -ErrorAction SilentlyContinue
        }
        if ($Fresh -or $ini -eq 'development' -or ($current -and $current -ne $ini)) {
            Copy-Item -Path $php_dir\php.ini-$ini -Destination $php_dir\php.ini -Force -ErrorAction Stop
        }
    }
    Set-Content -Path $php_dir\php.ini-current -Value $ini
    $ini_config_dir = Join-Path $Context.Source "configs\ini"
    $ini_files = @("$ini_config_dir\php.ini")
    foreach ($file in $Context.Config.ini.PSObject.Properties) {
        if ([version]$Context.Version -ge [version]$file.Value) {
            $ini_files += Join-Path $ini_config_dir $file.Name
        }
    }
    $settings = @(Get-Content -LiteralPath $ini_files)
    if ($Fresh -and $ini -eq 'production') {
        $settings += 'default_charset=UTF-8'
    }
    $settings += "extension_dir=$ext_dir"
    if ($CAPath) {
        $settings += "curl.cainfo=$CAPath", "openssl.cafile=$CAPath"
    }
    Add-Content -LiteralPath "$php_dir\php.ini" -Value $settings -ErrorAction Stop
}
