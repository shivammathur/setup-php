# Function to check if extension is enabled.
Function Test-Extension() {
  Param (
    [Parameter(Position = 0, Mandatory = $true)]
    [ValidateNotNull()]
    [string]
    $extension
  )
  $extension_info = Get-PhpExtension -Path $php_dir | Where-Object { $_.Name -eq $extension -or $_.Handle -eq $extension }
  return $null -ne $extension_info
}

# Function to add extension log.
Function Add-ExtensionLog() {
  Param (
    [Parameter(Position = 0, Mandatory = $true)]
    [ValidateNotNull()]
    $extension,
    [Parameter(Position = 1, Mandatory = $true)]
    [ValidateNotNull()]
    $message
  )
  if (Test-Extension $extension) {
    Add-Log $tick $extension $message
  } else {
    Add-Log $cross $extension "Could not install $extension on PHP $( $installed.FullVersion )"
  }
}

# Function to link dependencies to PHP directory.
Function Set-ExtensionPrerequisites
{
  Param (
    [Parameter(Position = 0, Mandatory = $true)]
    [ValidateNotNull()]
    [ValidateLength(1, [int]::MaxValue)]
    [string]
    $extension
  )
  $deps_dir = "$ext_dir\$extension-vc$($installed.VCVersion)-$arch"
  $deps = Get-ChildItem -Recurse -Path $deps_dir
  if ($deps.Count -ne 0) {
    # Symlink dependencies instead of adding the directory to PATH ...
    # as other actions change the PATH thus breaking extensions.
    $deps | ForEach-Object {
      New-Item -Itemtype SymbolicLink -Path $php_dir -Name $_.Name -Target $_.FullName -Force > $null 2>&1
    }
  } else {
    Remove-Item $deps_dir -Recurse -Force
  }
}

# Function to enable extension.
Function Enable-Extension() {
  Param (
    [Parameter(Position = 0, Mandatory = $true)]
    [ValidateNotNull()]
    [ValidateLength(1, [int]::MaxValue)]
    [string]
    $extension
  )
  Enable-ExtensionDependencies $extension
  Enable-PhpExtension -Extension $extension -Path $php_dir
  Set-ExtensionPrerequisites $extension
  Add-Log $tick $extension "Enabled"
}

# Function to add custom built PHP extension for nightly builds.
Function Add-ExtensionFromGithub {
  Param (
    [Parameter(Position = 0, Mandatory = $true)]
    [ValidateNotNull()]
    [ValidateLength(1, [int]::MaxValue)]
    [string]
    $extension
  )
  if($ts) { $ts_part = 'ts' } else { $ts_part = 'nts' }
  $repo = "$github/shivammathur/php-extensions-windows"
  $url = "$repo/releases/download/builds/php$version`_$ts_part`_$arch`_$extension.dll"
  Get-File -Url $url  -OutFile "$ext_dir\php_$extension.dll"
  if(Test-Path "$ext_dir\php_$extension.dll") {
    Enable-Extension $extension > $null
  } else {
    throw "Failed to download the $extension"
  }
}

# Only a successful tool install or an implicit dependency may supply PIE.
$pie_path = $null
$pie_url = $null

# Fetch implicit PIE in parallel. Wait for the verified PHAR before installing it.
Function Add-PieDependency {
  Param ([string] $url)
  $script:pie_url = $url
  . "$src\scripts\tools\phpstan.ps1"
  foreach ($release in $args) {
    if (-not (Test-PhpStanTurbo $release)) { continue }
    if ((Test-Path "$bin_dir\pie" -PathType Leaf) -and (Test-Path "$bin_dir\pie.bat" -PathType Leaf)) {
      Add-ToolsHelper pie >$null 2>&1
      if (Test-PieBinaries (Get-ToolVersion "$bin_dir\pie.bat" '-V')) {
        $script:pie_path = "$bin_dir\pie"
        break
      }
    }
    $script:pie_client = [Net.Http.HttpClient]::new()
    $pie_client.DefaultRequestHeaders.UserAgent.ParseAdd($tool_user_agent)
    $script:pie_download = $pie_client.GetByteArrayAsync($url)
    break
  }
}

# Install a prebuilt extension with PIE and enable it for the selected PHP.
Function Add-PieExtension {
  Param ([string] $extension, [string] $package)
  if (-not $pie_path -and $pie_url) {
    $prefetched = $null
    if ($pie_client) {
      try {
        $prefetched = $pie_download.GetAwaiter().GetResult()
      } catch {
        # Retry with the regular download and release fallback.
      } finally {
        $pie_client.Dispose()
      }
    }
    Add-Tool $pie_url pie '-V' -Prefetched $prefetched
  }
  if (-not $pie_path) { throw 'PIE was not installed' }
  $pie_args = @('install', $package, '--no-interaction', '--skip-enable-extension', '--no-build-tools-check', '--no-system-dependencies-check',
    "--with-php-path=$php_dir\php.exe", '--suppress-download-url-method=composer-default',
    '--suppress-download-url-method=pre-packaged-source', '--make-parallel-jobs=1')
  # Skip VCS version detection for PIE's own project and system library scans for prebuilt DLLs.
  $previous = $env:COMPOSER_ROOT_VERSION, $env:PKG_CONFIG_LIBDIR, $env:PKG_CONFIG_PATH
  try {
    $env:COMPOSER_ROOT_VERSION, $env:PKG_CONFIG_LIBDIR, $env:PKG_CONFIG_PATH = '1.0.0', $php_dir, $null
    & "$php_dir\php.exe" $pie_path @pie_args
    if ($LASTEXITCODE -ne 0) { throw "Could not install $package using PIE" }
  } finally {
    $env:COMPOSER_ROOT_VERSION, $env:PKG_CONFIG_LIBDIR, $env:PKG_CONFIG_PATH = $previous
  }
  Enable-PhpExtension -Extension $extension -Path $php_dir
  & "$php_dir\php.exe" -r 'exit(extension_loaded($argv[1]) ? 0 : 1);' -- $extension
  if ($LASTEXITCODE -ne 0) { throw "Could not load $extension" }
  Add-Log $tick $extension 'Installed and enabled'
}

# Function to add PHP extensions.
Function Add-Extension {
  Param (
    [Parameter(Position = 0, Mandatory = $true)]
    [ValidateNotNull()]
    [ValidateLength(1, [int]::MaxValue)]
    [string]
    $extension,
    [Parameter(Position = 1, Mandatory = $false)]
    [ValidateNotNull()]
    [ValidateSet('stable', 'beta', 'alpha', 'devel', 'snapshot')]
    [string]
    $stability = 'stable',
    [Parameter(Position = 2, Mandatory = $false)]
    [ValidateNotNull()]
    [ValidatePattern('^\d+(\.\d+){0,3}$')]
    [string]
    $extension_version = ''
  )
  $minimum_stability_requested = $PSBoundParameters.ContainsKey('stability') -and $extension_version -eq ''
  $extension_backup = ''
  $restore_startup_errors = $false
  try {
    $deps_dir = "$ext_dir\$extension-vc$($installed.VCVersion)-$arch"
    New-Item $deps_dir -Type Directory -Force > $null 2>&1
    $cached = $extension_version -ne '' -and (Test-Path "$ext_dir\$extension-$extension_version")
    $extension_info = $null
    if(-not $cached) {
      $extension_info = Get-PhpExtension -Path $php_dir | Where-Object { $_.Name -eq $extension -or $_.Handle -eq $extension }
    }
    # Only suppress startup errors while probing a cached DLL or replacing an installed DLL.
    if($cached -or (($minimum_stability_requested -or ($extension_version -ne '' -and $extension_info.Version -ne $extension_version)) -and (Test-Path "$ext_dir\php_$extension.dll"))) {
      $startup_errors = Get-PhpIniKey -Key display_startup_errors -Path "$php_dir\php.ini"
      if($startup_errors -notmatch '^(0|off|false|no)$') {
        $restore_startup_errors = $true
        Set-PhpIniKey -Key display_startup_errors -Value Off -Path "$php_dir\php.ini"
      }
    }
    if($cached) {
      # Preserve the active DLL before probing a cache entry for another PHP build.
      if(Test-Path "$ext_dir\php_$extension.dll") {
        $extension_info = Get-PhpExtension -Path "$ext_dir\php_$extension.dll"
        $backup_name = if($extension_info.Version) { "$extension-$($extension_info.Version)" } else { "$extension.bak" }
        Copy-Item "$ext_dir\php_$extension.dll" "$ext_dir\$backup_name" -Force -ErrorAction Stop
        $extension_backup = "$ext_dir\$backup_name"
      }
      Copy-Item "$ext_dir\$extension-$extension_version" "$ext_dir\php_$extension.dll" -Force
      try {
        Enable-ExtensionDependencies $extension
        Enable-PhpExtension -Extension $extension -Path $php_dir
        Set-ExtensionPrerequisites $extension
        $cached_extension = Get-PhpExtension -Path $php_dir | Where-Object { ($_.Name -eq $extension -or $_.Handle -eq $extension) -and $_.State -eq 'Enabled' }
        if($null -ne $cached_extension) {
          Add-Log $tick $extension "Enabled"
          return
        }
      } catch {
        Write-Verbose "Could not enable cached ${extension}: $_"
      }
      # A cached DLL may target another PHP build; install it again if it did not load.
      Remove-Item "$ext_dir\php_$extension.dll" -Force
      $extension_info = $null
    }
    if ($null -ne $extension_info -and ($extension_info.State -eq 'Builtin' -or (-not $minimum_stability_requested -and ($extension_version -eq '' -or $extension_info.Version -eq $extension_version)))) {
      switch ($extension_info.State) {
        'Builtin' {
          Add-Log $tick $extension "Enabled"
        }
        'Enabled' {
          Add-Log $tick $extension "Enabled"
        }
        default {
          Enable-Extension $extension_info.Handle
        }
      }
    }
    else {
      if(($version -match $nightly_versions) -and (Select-String -Path $src\configs\windows_extensions -Pattern $extension -SimpleMatch -Quiet)) {
        Add-ExtensionFromGithub $extension
      } else {
        # Patch till DLLs for PHP 8.1 and above are released as stable.
        $minimumStability = $stability
        if ($version -match '8.[1-4]' -and $stability -eq 'stable') {
          $minimumStability = 'snapshot'
        }
        if ($extension -eq 'msgpack' -and $version -match '^5\.[3-6]$' -and -not $PSBoundParameters.ContainsKey('stability')) {
          $minimumStability = 'beta'
        }
        $maximumStability = if ($extension_version -eq '') { 'stable' } else { $stability }

        $params = @{ Extension = $extension; MinimumStability = $minimumStability; MaximumStability = $maximumStability; Path = $php_dir; AdditionalFilesPath = $deps_dir; NoDependencies = $true }
        if ($extension_version -ne '')
        {
          $params["Version"] = $extension_version
        }
        # If extension for a different version exists
        if(Test-Path $ext_dir\php_$extension.dll) {
          # Keep backups outside PhpManager's DLL scan and reuse known versions as cache entries.
          $backup_name = if($extension_info.Version) { "$extension-$($extension_info.Version)" } else { "$extension.bak" }
          Move-Item $ext_dir\php_$extension.dll "$ext_dir\$backup_name" -Force -ErrorAction Stop
          $extension_backup = "$ext_dir\$backup_name"
        }
        Install-PhpExtension @params
        Set-ExtensionPrerequisites $extension
      }
      Add-Log $tick $extension "Installed and enabled"
    }
    if($extension_version -ne '' -and (Test-Path "$ext_dir\php_$extension.dll")) {
      Copy-Item "$ext_dir\php_$extension.dll" "$ext_dir\$extension-$extension_version" -Force
    }
  } catch {
    if($extension_backup -ne '') {
      Copy-Item $extension_backup "$ext_dir\php_$extension.dll" -Force
    }
    Add-Log $cross $extension "Could not install $extension on PHP $( $installed.FullVersion )"
  } finally {
    if($restore_startup_errors) {
      if($null -eq $startup_errors) {
        Set-PhpIniKey -Key display_startup_errors -Delete -Path "$php_dir\php.ini"
      } else {
        Set-PhpIniKey -Key display_startup_errors -Value $startup_errors -Path "$php_dir\php.ini"
      }
    }
  }
}

# Function to get a map of extensions and their dependent shared extensions.
Function Get-ExtensionMap {
  php -d'error_reporting=0' $src\scripts\extensions\extension_map.php $env:TEMP\map$version.orig
}

# Function to enable extension dependencies which are also extensions.
Function Enable-ExtensionDependencies {
  Param (
    [Parameter(Position = 0, Mandatory = $true)]
    [ValidateNotNull()]
    [ValidateLength(1, [int]::MaxValue)]
    [string]
    $extension
  )
  if (-not(Test-Path $env:TEMP\extdisabled\$extension)) {
    return
  }
  Get-ExtensionMap
  $entry = findstr /r "$extension`:.*" $env:TEMP\map$version.orig
  if($entry) {
    $entry.split(':')[1].trim().split(' ') | ForEach-Object {
      if (-not(php -m | findstr -i $_)) {
        Enable-PhpExtension -Extension $_ -Path $php_dir
      }
    }
  }
  Remove-Item $env:TEMP\extdisabled\$extension -Force
}

# Function to disable dependent extensions.
Function Disable-DependentExtensions() {
  Param (
    [Parameter(Position = 0, Mandatory = $true)]
    [ValidateNotNull()]
    [ValidateLength(1, [int]::MaxValue)]
    [string]
    $extension
  )
  Select-String -Pattern ".*:.*\s$extension(\s|$)" $env:TEMP\map$version.orig | ForEach-Object {
    $dependent = $_.Matches[0].Value.split(':')[0];
    Disable-ExtensionHelper -Extension $dependent -DisableDependents
    Add-Log $tick ":$extension" "Disabled $dependent as it depends on $extension"
  }
}

# Helper function to disable an extension.
Function Disable-ExtensionHelper() {
  Param (
    [Parameter(Position = 0, Mandatory = $true)]
    [ValidateNotNull()]
    [ValidateLength(1, [int]::MaxValue)]
    [string]
    $extension,
    [switch] $DisableDependents
  )
  Get-ExtensionMap
  if($DisableDependents) {
    Disable-DependentExtensions $extension
  }
  Disable-PhpExtension -Extension $extension -Path $php_dir
  New-Item $env:TEMP\extdisabled -Type Directory -Force > $null 2>&1
  New-Item $env:TEMP\extdisabled\$extension -Type File -Force > $null 2>&1
}

# Function to disable an extension.
Function Disable-Extension() {
  Param (
    [Parameter(Position = 0, Mandatory = $true)]
    [ValidateNotNull()]
    [ValidateLength(1, [int]::MaxValue)]
    [string]
    $extension,
    [Parameter(Position = 1, Mandatory = $false)]
    [ValidateNotNull()]
    [ValidateLength(1, [int]::MaxValue)]
    [string]
    $DisableDependents
  )
  if(php -m | findstr -i $extension) {
    if(Test-Path $ext_dir\php_$extension.dll) {
      try {
        $params = @{ Extension = $extension; DisableDependents = ($DisableDependents -ne 'false') }
        Disable-ExtensionHelper @params
        Add-Log $tick ":$extension" "Disabled"
      } catch {
        Add-Log $cross ":$extension" "Could not disable $extension on PHP $($installed.FullVersion)"
      }
    } else {
      Add-Log $cross ":$extension" "Could not disable $extension on PHP $($installed.FullVersion) as it not a shared extension"
    }
  } elseif(Test-Path $ext_dir\php_$extension.dll) {
    Add-Log $tick ":$extension" "Disabled"
  } else {
    Add-Log $tick ":$extension" "Could not find $extension on PHP $($installed.FullVersion)"
  }
}

# Function to disable shared extensions.
Function Disable-AllShared() {
  Get-ExtensionMap
  (Get-Content $php_dir\php.ini) | Where-Object {$_ -notmatch '^(zend_)?extension\s*='} | Set-Content $php_dir\php.ini
  New-Item $env:TEMP\extdisabled\$version -Type Directory -Force > $null 2>&1
  Get-Childitem $ext_dir\*.dll | ForEach-Object {
    New-Item ("$env:TEMP\extdisabled\$version\" + ($_.Name.split('.')[0].split('_')[1])) -Type File -Force > $null 2>&1
  }
  Add-Log $tick "none" "Disabled all shared extensions"
}

# Function to handle request to add PECL.
Function Add-Pecl() {
  Add-Log $tick "PECL" "Use extensions input to setup PECL extensions on windows"
}
