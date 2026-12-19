function New-PhpContext
{
    <#
    .Synopsis
    Resolves the Windows setup settings for a PHP installation.

    .Parameter Source
    The source directory containing the setup configuration.

    .Parameter Version
    The requested PHP series or 'pre' to use the installed series.

    .Parameter Ini
    The requested PHP configuration template.

    .Outputs
    The build settings, runner paths and download state.
    #>
    [OutputType([hashtable])]
    param (
        [string]$Source,
        [string]$Version,
        [string]$Ini
    )
    $config = Get-Content "$Source/configs/windows.json" -Raw | ConvertFrom-Json
    $versions = Get-Content "$Source/configs/php-versions.json" -Raw | ConvertFrom-Json
    $selfHosted = -not $env:ImageOS -and -not $env:ImageVersion
    $phpDir = $config.phpRoot
    $binDir = $phpDir
    $profilePath = "$PSHOME\Profile.ps1"
    if ($selfHosted) {
        $phpDir += $Version
        $binDir = $config.binDir
        $profilePath = "$env:TEMP\setup-php.ps1"
    }
    $arch = if ([Environment]::Is64BitOperatingSystem -and
        ($Version -eq 'pre' -or [version]$Version -ge [version]$config.minimumX64)) {
        $config.architectures.'64'
    } else {
        $config.architectures.'32'
    }

    return @{
        Source = $Source
        Config = $config
        Version = $Version
        NightlyVersion = [version]$versions.nightly
        Nightly = $Version -ne 'pre' -and [version]$Version -ge [version]$versions.nightly
        Ini = $Ini
        Architecture = $arch
        ThreadSafe = $env:PHPTS -match '^z?ts$'
        Debug = $env:DEBUG -eq 'true'
        Update = $env:update -ne 'false'
        SelfHosted = $selfHosted
        PhpDir = $phpDir
        BinDir = $binDir
        ExtDir = "$phpDir\ext"
        Profile = $profilePath
        Builder = $config.phpBuilder
        Manifest = $null
        Downloads = $null
    }
}
