param (
  [Parameter(Position = 0, Mandatory = $true)]
  [ValidateNotNull()]
  [ValidateLength(1, [int]::MaxValue)]
  [string]
  $version = '8.6',
  [Parameter(Position = 1, Mandatory = $true)]
  [ValidateNotNull()]
  [ValidateLength(1, [int]::MaxValue)]
  [string]
  $ini = 'production'
)

# Function to log start of a operation.
Function Step-Log($message) {
  printf "\n\033[90;1m==> \033[0m\033[37;1m%s \033[0m\n" $message
}

# Function to log result of a operation.
Function Add-Log($mark, $subject, $message) {
  if ($mark -eq $tick) {
    printf "\033[32;1m%s \033[0m\033[34;1m%s \033[0m\033[90;1m%s \033[0m\n" $mark $subject $message
  } else {
    printf "\033[31;1m%s \033[0m\033[34;1m%s \033[0m\033[90;1m%s \033[0m\n" $mark $subject $message
    if($env:fail_fast -eq 'true') {
      Write-Error $message -ErrorAction Stop
    }
  }
}

# Function to run sensitive code without tracing. Expand tokens inside the script block.
Function Invoke-WithoutTrace([scriptblock]$Script) {
  Set-PSDebug -Off
  $previous_trace = $setup_php_trace
  $setup_php_trace = 0
  try {
    & $Script
  } finally {
    Set-PSDebug -Trace $previous_trace
  }
}

# Function to set output on GitHub Actions.
Function Set-Output() {
  param(
    [Parameter(Position = 0, Mandatory = $true)]
    [ValidateNotNull()]
    [ValidateLength(1, [int]::MaxValue)]
    [string]
    $output,
    [Parameter(Position = 1, Mandatory = $true)]
    [ValidateNotNull()]
    [ValidateLength(1, [int]::MaxValue)]
    [string]
    $value
  )
  if ($env:GITHUB_ACTIONS -eq 'true') {
    Add-Content "$output=$value" -Path $env:GITHUB_OUTPUT -Encoding utf8
  }
}

# Function to add a line to a powershell profile safely.
Function Add-ToProfile {
  param(
    [Parameter(Position = 0, Mandatory = $true)]
    [ValidateNotNull()]
    [ValidateLength(1, [int]::MaxValue)]
    [string]
    $input_profile,
    [Parameter(Position = 1, Mandatory = $true)]
    [ValidateNotNull()]
    [ValidateLength(1, [int]::MaxValue)]
    [string]
    $search,
    [Parameter(Position = 2, Mandatory = $true)]
    [ValidateNotNull()]
    [ValidateLength(1, [int]::MaxValue)]
    [string]
    $value
  )
  if($null -eq (Get-Content $input_profile | findstr $search)) {
    Add-Content -Path $input_profile -Value $value
  }
}

# Function to fetch PATH from the registry.
Function Get-PathFromRegistry {
  $env:Path = [System.Environment]::GetEnvironmentVariable("Path","User") + ";" +
          [System.Environment]::GetEnvironmentVariable("Path","Machine")
  Add-ToProfile $current_profile 'Get-PathFromRegistry' 'Function Get-PathFromRegistry { $env:Path = [System.Environment]::GetEnvironmentVariable("Path", "User") + ";" + [System.Environment]::GetEnvironmentVariable("Path", "Machine") }; Get-PathFromRegistry'
}

# Function to add a location to PATH.
Function Add-Path {
  param(
    [string]$PathItem,
    [switch]$Force
  )
  if(-not($Force) -and "$env:PATH;".contains("$PathItem;")) {
    return
  }
  if ($env:GITHUB_PATH) {
    Add-Content $PathItem -Path $env:GITHUB_PATH -Encoding utf8
    $env:PATH += "$PathItem;"
  } else {
    $newPath = (Get-ItemProperty -Path 'hkcu:\Environment' -Name PATH).Path.replace("$PathItem;", '')
    $newPath = $PathItem + ';' + $newPath
    Set-ItemProperty -Path 'hkcu:\Environment' -Name Path -Value $newPath
    Get-PathFromRegistry
  }
}

# Function to add an environment variable.
Function Add-Env {
  param(
    [string]$EnvName,
    [string]$EnvValue
  )
  if ($env:GITHUB_ENV) {
    Add-Content "$EnvName=$EnvValue" -Path $env:GITHUB_ENV -Encoding utf8
  } else {
    Set-ItemProperty -Path 'hkcu:\Environment' -Name $EnvName -Value $EnvValue
    Add-ToProfile $current_profile $EnvName "`$env:$EnvName=`"$EnvValue`""
  }
}

# Function to add environment variables using a PATH.
Function Add-EnvPATH {
  param(
    [string]$EnvPATH
  )
  if(-not(Test-Path $EnvPATH)) {
    return
  }
  $env_file = $env:GITHUB_ENV
  $env_data = Get-Content -Path $EnvPATH
  if (-not($env:GITHUB_ENV)) {
    $env_file = $current_profile
    $env_data = $env_data | ForEach-Object { '$env:' + $_ }
  }
  $env_data | Add-Content -Path $env_file -Encoding utf8
}

# Function to fetch a file from a URL.
Function Get-File {
  param (
    [string]$Url,
    [string]$FallbackUrl,
    [string]$OutFile = '',
    [int]$Retries = 3,
    [int]$TimeoutSec = 0
  )

  for ($i = 0; $i -lt $Retries; $i++) {
    try {
      if($OutFile -ne '') {
        Invoke-WebRequest -Uri $Url -OutFile $OutFile -TimeoutSec $TimeoutSec
      } else {
        Invoke-WebRequest -Uri $Url -TimeoutSec $TimeoutSec
      }
      break;
    } catch {
      if ($i -eq ($Retries - 1)) {
        if($FallbackUrl) {
          try {
            if($OutFile -ne '') {
              Invoke-WebRequest -Uri $FallbackUrl -OutFile $OutFile -TimeoutSec $TimeoutSec
            } else {
              Invoke-WebRequest -Uri $FallbackUrl -TimeoutSec $TimeoutSec
            }
          } catch {
            throw "Failed to download the assets from $Url and $FallbackUrl"
          }
        } else {
          throw "Failed to download the assets from $Url"
        }
      }
    }
  }
}

# Function to get an asset name from the PHP builder release manifest.
Function Get-PhpReleaseAsset {
  param (
    [ValidateSet('php', 'debug')]
    [string]$Type,
    [ValidateSet('stable', 'dev')]
    [string]$Stability = 'stable'
  )

  if($null -eq $script:php_manifest) {
    if ($downloads.Manifest) {
      $script:php_manifest = $downloads.Manifest.GetAwaiter().GetResult() | ConvertFrom-Json
    } else {
      $script:php_manifest = Invoke-RestMethod "$php_builder/releases/download/php$version/manifest.json"
    }
  }
  $thread_safety = if($ts) { 'ts' } else { 'nts' }
  $asset = $script:php_manifest.$Stability.$Type.$thread_safety.$arch
  if($null -eq $asset) {
    throw "Asset not found in the php$version release manifest"
  }
  return $asset
}

# Function to make sure printf is in PATH.
Function Add-Printf {
  if (-not(Test-Path "C:\Program Files\Git\usr\bin\printf.exe")) {
    if(Test-Path "C:\msys64\usr\bin\printf.exe") {
      New-Item -Path $bin_dir\printf.exe -ItemType SymbolicLink -Value C:\msys64\usr\bin\printf.exe -Force > $null 2>&1
    } else {
      Get-File -Url "$github/shivammathur/printf/releases/latest/download/printf-x64.zip" -OutFile "$bin_dir\printf.zip"
      Expand-Archive -Path $bin_dir\printf.zip -DestinationPath $bin_dir -Force
    }
  } else {
    New-Item -Path $bin_dir\printf.exe -ItemType SymbolicLink -Value "C:\Program Files\Git\usr\bin\printf.exe" -Force > $null 2>&1
  }
}

# Function to get a clean Powershell profile.
Function Get-CleanPSProfile {
  if(-not(Test-Path -LiteralPath $profile)) {
    New-Item -Path $profile -ItemType "file" -Force > $null 2>&1
  }
  Set-Content $current_profile -Value ''
  Add-ToProfile $profile $current_profile.replace('\', '\\') ". $current_profile"
}

# Function to install a powershell package from GitHub.
Function Install-PSPackage() {
  param(
    [Parameter(Position = 0, Mandatory = $true)]
    $package,
    [Parameter(Position = 1, Mandatory = $true)]
    $psm1_path,
    [Parameter(Position = 2, Mandatory = $true)]
    $url,
    [Parameter(Position = 3, Mandatory = $true)]
    $cmdlet
  )
  $module_path = "$bin_dir\$psm1_path.psm1"
  $imported = $false
  try {
    if(-not (Test-Path $module_path -PathType Leaf)) {
      $zip_file = "$bin_dir\$package.zip"
      if ($downloads.Manager -and $package -eq 'PhpManager') {
        try {
          [IO.File]::WriteAllBytes($zip_file, $downloads.Manager.GetAwaiter().GetResult())
        } catch {
          Get-File -Url $url -OutFile $zip_file
        }
        [IO.Compression.ZipFile]::ExtractToDirectory($zip_file, $bin_dir, $true)
      } else {
        Get-File -Url $url -OutFile $zip_file
        Expand-Archive -Path $zip_file -DestinationPath $bin_dir -Force -ErrorAction Stop
      }
    }
    Import-Module $module_path -ErrorAction Stop
    $imported = $null -ne (Get-Command $cmdlet -ErrorAction SilentlyContinue)
  } catch { }
  if($imported) {
    Add-ToProfile $current_profile "$package-search" "Import-Module $module_path"
  } else {
    Install-Module -Name $package -Force
  }
}

# Function to add CA certificates to PHP.
Function Add-PhpCAInfo {
  try {
    Update-PhpCAInfo -Path $php_dir -Source Curl
  } catch {
    Add-Log $cross PHP "Could not fetch CA certificate bundle from Curl"
    Update-PhpCAInfo -Path $php_dir -Source CurrentUser
  }
}

# Function to set OpenSSL config.
Function Add-OpenSSLConf {
  try {
    Set-OpenSSLConf -Target User
  } catch {
    New-Item $php_dir\extras\openssl.cnf -Type File -Force > $null 2>&1
    Set-OpenSSLConf -Path $php_dir\extras\openssl.cnf -Target User
  }
  Add-Env -EnvName OPENSSL_CONF -EnvValue $env:OPENSSL_CONF
}

# Function to set PHP config.
Function Add-PhpConfig {
  $current = Get-Content -Path $php_dir\php.ini-current -ErrorAction SilentlyContinue
  if($ini -eq 'development' -or ($ini -eq 'production' -and $current -and $current -ne 'production')) {
    Copy-Item -Path $php_dir\php.ini-$ini -Destination $php_dir\php.ini -Force
  } elseif ($ini -eq 'none') {
    Set-Content -Path $php_dir\php.ini -Value ''
  }
  Set-Content -Path $php_dir\php.ini-current -Value $ini
  $ini_config_dir = "$src\configs\ini"
  $ini_files = @("$ini_config_dir\php.ini")
  $version -match $jit_versions -and ($ini_files += ("$ini_config_dir\jit.ini")) > $null 2>&1
  $version -match $xdebug3_versions -and ($ini_files += ("$ini_config_dir\xdebug.ini")) > $null 2>&1
  $settings = @(Get-Content -Path $ini_files)
  $settings += "extension_dir=$ext_dir"
  if ($ca_path) {
    $settings += "curl.cainfo=$ca_path", "openssl.cafile=$ca_path"
  }
  Add-Content -Path $php_dir\php.ini -Value $settings
}

# Function to install PHP directly from the GitHub releases cache.
Function Install-PhpFromCache {
  param([switch] $Update)
  $asset = Get-PhpReleaseAsset -Type php
  $url = "$php_builder/releases/download/php$version/$asset"
  if ($fast_php) {
    if (!$downloads.Archive) { Start-PhpArchive }
    $archive = "$php_dir\$asset"
    try {
      [IO.File]::WriteAllBytes($archive, $downloads.Archive.GetAwaiter().GetResult())
    } catch {
      Get-File -Url $url -FallbackUrl $php_windows/releases/archives/$asset -OutFile $archive
    }
    Install-HostedPhp $archive $php_manifest.stable.version
    if (!$Update) {
      Set-PhpDownloadCache -Path $php_dir CurrentUser
      Copy-Item -Path $php_dir\php.ini-production -Destination $php_dir\php.ini -Force -ErrorAction Stop
    }
    return
  }
  Get-File -Url $url -FallbackUrl $php_windows/releases/archives/$asset -OutFile $php_dir\$asset
  Set-PhpDownloadCache -Path $php_dir CurrentUser
  $php_manager = Get-Module PhpManager
  & $php_manager {
    param($url, $path)
    $php_version = Get-PhpVersionFromUrl -Url $url -ReleaseState Release
    Install-PhpFromUrl -Url $url -Path $path -PhpVersion $php_version -InstallVCRedist $true
  } $url $php_dir
  $ini_path = "$php_dir\php.ini"
  Copy-Item -Path $php_dir\php.ini-production -Destination $ini_path -Force
  Set-PhpIniKey -Key date.timezone -Value UTC -Path $ini_path
  Set-PhpIniKey -Key default_charset -Value UTF-8 -Path $ini_path
  Set-PhpIniKey -Key extension_dir -Value $ext_dir -Path $ini_path
}

# Function to add debug symbols to PHP.
Function Add-DebugSymbols {
  $stability = if ($version -match $nightly_versions) { 'dev' } else { 'stable' }
  $asset = Get-PhpReleaseAsset -Type debug -Stability $stability
  Get-File -Url $php_builder/releases/download/php$version/$asset -FallbackUrl $php_windows/releases/archives/$asset -OutFile $php_dir\$asset
  Expand-Archive -Path $php_dir\$asset -DestinationPath $php_dir -Force
  Get-ChildItem -Path $php_dir -Filter php_*.pdb | Move-Item -Destination $ext_dir
}

# Function to install nightly version of PHP
Function Install-PhpNightly {
  Get-File -Url $php_builder/releases/latest/download/Get-PhpNightly.ps1 -FallbackUrl https://dl.cloudsmith.io/public/shivammathur/php-builder-windows/raw/files/Get-PhpNightly.ps1 -OutFile $php_dir\Get-PhpNightly.ps1 > $null 2>&1
  & $php_dir\Get-PhpNightly.ps1 -Architecture $arch -ThreadSafe $ts -Path $php_dir -Version $version > $null 2>&1
  if(Test-Path $php_dir\COMMIT) {
    return " ($( Get-Content $php_dir\COMMIT ))"
  }
  return;
}

# Variables
$tick = ([char]8730)
$cross = ([char]10007)
$php_dir = 'C:\tools\php'
$ext_dir = "$php_dir\ext"
$bin_dir = $php_dir
$github = 'https://github.com'
$php_builder = "$github/shivammathur/php-builder-windows"
$php_windows = 'https://downloads.php.net/~windows'
$php_manifest = $null
$current_profile = "$env:TEMP\setup-php.ps1"
$ProgressPreference = 'SilentlyContinue'
$jit_versions = '8.[0-9]'
$nightly_versions = '8.[7-9]'
$xdebug3_versions = "7.[2-4]|8.[0-9]"
$enable_extensions = ('openssl', 'curl', 'mbstring')

$setup_php_trace = 0
if ($env:SETUP_PHP_TRACE -match '^[12]$') {
  $setup_php_trace = [int]$env:SETUP_PHP_TRACE
  Set-PSDebug -Trace $setup_php_trace
}

$arch = 'x64'
if(-not([Environment]::Is64BitOperatingSystem) -or $version -lt '7.0') {
  $arch = 'x86'
}

$ts = ($env:PHPTS -match '^z?ts$')
if(-not($ts)) {
  $env:PHPTS = '-nts'
} else {
  $env:PHPTS = ''
}

if ( $env:GITHUB_ACTIONS -eq 'true') {
  $env:GROUP = '::group::'
  $env:END_GROUP = '::endgroup::'
} else {
  $env:GROUP = ''
  $env:END_GROUP = ''
}

if(-not($env:ImageOS) -and -not($env:ImageVersion)) {
  if($env:RUNNER -eq 'github') {
    Add-Log $cross "Runner" "Runner set as github in self-hosted environment"
    Write-Error "Runner set as github in self-hosted environment" -ErrorAction Stop
  }
  $bin_dir = 'C:\tools\bin'
  $php_dir = "$php_dir$version"
  $ext_dir = "$php_dir\ext"
  Get-CleanPSProfile >$null 2>&1
  New-Item $bin_dir -Type Directory -Force > $null 2>&1
  Add-Path -PathItem $bin_dir
  if($version -lt 5.6) {
    Add-Log $cross "PHP" "PHP $version is not supported on self-hosted runner"
    Start-Sleep 1
    Write-Error "PHP $version is not supported on self-hosted runner" -ErrorAction Stop
  }
  if ($null -eq (Get-Module -ListAvailable -Name VcRedist)) {
    Install-Module -Name VcRedist -Force
  }
  New-Item $php_dir -Type Directory -Force > $null 2>&1
  Add-Path -PathItem $php_dir
  setx PHPROOT $php_dir >$null 2>&1
  Add-Env -EnvName RUNNER_TOOL_CACHE -EnvValue $env:TEMP
} else {
  $current_profile = "$PSHOME\Profile.ps1"
  if(-not(Test-Path -LiteralPath $current_profile)) {
    New-Item -Path $current_profile -ItemType "file" -Force >$null 2>&1
  }
  Add-Path -PathItem $bin_dir -Force
}

$src = Join-Path -Path $PSScriptRoot -ChildPath \..
. $src\scripts\tools\add_tools.ps1
. $src\scripts\extensions\add_extensions.ps1

$downloads = $null
$ca_path = $null
$php_manager_url = "$github/mlocati/powershell-phpmanager/releases/latest/download/PhpManager.zip"
$fast_php = ($env:ImageOS -or $env:ImageVersion) -and $env:RUNNER_ENVIRONMENT -ne 'self-hosted' -and
  $env:RUNNER_ARCH -eq 'X64' -and !$ts -and $env:DEBUG -ne 'true' -and $version -match '^(8\.[0-6]|pre)$'
if ($fast_php) {
  . $src\scripts\win32-fast.ps1
  $downloads = Start-PhpDownloads -ToolUrls (Get-ComposerPrefetchUrl)
}

Add-Printf >$null 2>&1
Step-Log "Setup PhpManager"
if ($downloads.Manifest) {
  try {
    Start-PhpArchive
  } catch {
    Write-Verbose "Could not prefetch the PHP archive: $_"
    $downloads.Manifest = $null
  }
}
Install-PSPackage PhpManager PhpManager\PhpManager $php_manager_url Get-Php >$null 2>&1
Add-Log $tick "PhpManager" "Installed"

Step-Log "Setup PHP"
$installed = $null
if (Test-Path -LiteralPath $php_dir -PathType Container) {
  try {
    if(Test-Path $php_dir\php.ini) {
      Rename-Item -Path $php_dir\php.ini -NewName 'php.ini.bak'
    }
    $installed = Get-Php -Path $php_dir -ErrorAction SilentlyContinue 2>$null 3>$null
    if(Test-Path $php_dir\php.ini.bak) {
      Rename-Item -Path $php_dir\php.ini.bak -NewName 'php.ini'
    }
  } catch { }
}
$status = "Installed"
$extra_version = ""
if($version -eq 'pre') {
  if($null -ne $installed) {
    $version = $installed.MajorMinorVersion
    $fast_php = $fast_php -and $version -match '^8\.[0-6]$'
  } else {
    Add-Log $cross "PHP" "No pre-installed PHP version found"
    Write-Error "No pre-installed PHP version found" -ErrorAction Stop
  }
}
if ($null -eq $installed -or -not("$($installed.Version).".StartsWith(($version -replace '^(\d+(\.\d+)*).*', '$1.'))) -or $ts -ne $installed.ThreadSafe) {
  if ($version -lt '7.0' -and ($null -eq (Get-Module -ListAvailable -Name VcRedist))) {
    Install-PSPackage VcRedist VcRedist-4.1.527\VcRedist\VcRedist "$github/aaronparker/VcRedist/archive/v4.1.527.zip" Get-VcList >$null 2>&1
  }
  try {
    if ($version -match $nightly_versions) {
      $extra_version = Install-PhpNightly
    } else {
      try {
        Install-PhpFromCache > $null 2>&1
      } catch {
        Write-Verbose "Falling back to Install-Php: $_"
        $fast_php = $false
        Install-Php -Version $version -Architecture $arch -ThreadSafe $ts -InstallVC -Path $php_dir -TimeZone UTC -InitialPhpIni production -Force > $null 2>&1
      }
    }
  } catch {
    throw "Could not install PHP $version. $_"
  }
} else {
  if($env:update -ne 'false' -or $env:DEBUG -eq 'true' -or $ts) {
    if ($fast_php) {
      try {
        Update-HostedPhp
      } catch {
        Write-Verbose "Falling back to Update-Php: $_"
        $fast_php = $false
      }
    }
    if (!$fast_php) { Update-Php $php_dir >$null 2>&1 }
    $status = "Updated to"
  } else {
    $status = "Found"
  }
}

if ($fast_php) {
  try {
    $ca_path = Save-PhpCAInfo
  } catch {
    Write-Verbose "Falling back to PhpManager for CA certificates: $_"
  }
}
Add-PhpConfig

if($env:DEBUG -eq 'true') {
  Add-DebugSymbols
}

$installed = Get-Php -Path $php_dir
if($installed.MajorMinorVersion -ne $version) {
  Add-Log $cross "PHP" "Could not setup PHP $version"
  Write-Error "Could not setup PHP $version" -ErrorAction Stop
}
if($version -lt "5.5") {
  ('libeay32.dll', 'ssleay32.dll') | ForEach-Object -Parallel { Invoke-WebRequest -Uri "$using:php_builder/releases/download/openssl-1.0.2u/$_" -OutFile $using:php_dir\$_ >$null 2>&1 }
} elseif($version -lt "8.5") {
  $enable_extensions += ('opcache')
}
if($version -ge "8.5" -and (Test-Path $ext_dir\php_opcache.dll)) {
  Remove-Item $ext_dir\php_opcache.dll -Force
}
if ($fast_php) {
  $bundled_extensions = Get-BundledExtensions
}
if (!$fast_php -or !(Enable-BundledExtensions $enable_extensions)) {
  Enable-PhpExtension -Extension ($enable_extensions | Where-Object { Test-Path $ext_dir\php_$_.dll }) -Path $php_dir
}
if (!$ca_path) { Add-PhpCAInfo }
Add-OpenSSLConf
if ($downloads) {
  try {
    foreach ($request in $downloads.Tools.GetEnumerator()) {
      Receive-ToolDownload $request.Key $request.Value
    }
  } finally {
    $downloads.Client.Dispose()
    $downloads = $null
  }
}
Copy-Item -Path $src\configs\pm\*.json -Destination $env:RUNNER_TOOL_CACHE
Set-Output php-version $($installed.FullVersion)
Add-Log $tick "PHP" "$status PHP $($installed.FullVersion)$extra_version"
