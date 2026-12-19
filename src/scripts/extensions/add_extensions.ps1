# Function to check if extension is enabled.
Function Test-Extension() {
  Param (
    [Parameter(Position = 0, Mandatory = $true)]
    [ValidateNotNull()]
    [string]
    $extension
  )
  return (Get-LoadedExtension $extension) -or (Get-LocalExtension $extension)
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
  if (!(Test-Path -LiteralPath $deps_dir)) { return }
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
    $extension,
    $Info
  )
  Enable-ExtensionDependencies $extension
  Set-ExtensionPrerequisites $extension
  Enable-LocalExtension -Extension $extension -Info $Info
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

# Install a prebuilt extension with PIE and enable it for the selected PHP.
Function Add-PieExtension {
  Param ([string] $extension, [string] $package)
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
  Enable-LocalExtension -Extension $extension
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
  $explicit = $PSBoundParameters.ContainsKey('stability') -or [bool]$extension_version
  $backup = $null
  $restore_startup_errors = $false
  try {
    # A module can be loaded from outside extension_dir. Only a matching pin
    # or a built-in can bypass installation when a version was requested.
    if ($extension_version) {
      $active = Get-LoadedExtensionVersion $extension
      if (Test-ExtensionVersion $active $extension_version $stability) {
        Add-Log $tick $extension 'Enabled'
        return
      }
    }
    $info = Get-LocalExtension $extension
    if (!$info -and (Get-LoadedExtension $extension -NoIni:$explicit)) {
      Add-Log $tick $extension 'Enabled'
      return
    }

    $bundled = $info -and ($info.Version -eq $installed.FullVersion -or ($version -like '5.*' -and !$info.Version))
    $use_local = $info -and ($bundled -or !$explicit -or
      ($extension_version -and (Test-ExtensionVersion $info.Version $extension_version $stability)))
    if ($use_local) {
      Enable-Extension $extension -Info $info
      if (!$extension_version -or $bundled) {
        Add-Log $tick $extension 'Enabled'
        return
      }
    }

    $dll = if ($info) { $info.Filename } else { Join-Path $ext_dir "php_$extension.dll" }
    $cache = Join-Path $ext_dir "$extension-$extension_version"
    $message = 'Enabled'
    $from_cache = $false
    if (!$use_local) {
      $cached = $extension_version -and [IO.File]::Exists($cache)
      $exists = [IO.File]::Exists($dll)
      if ($cached -or ($exists -and !$info)) {
        $startup_errors = Get-PhpIniKey -Key display_startup_errors -Path $installed.IniPath
        if ($startup_errors -notmatch '^(0|off|false|no)$') {
          $restore_startup_errors = $true
          Set-PhpIniKey -Key display_startup_errors -Value Off -Path $installed.IniPath
        }
      }
      if ($exists) {
        $name = if ($info.Version -and $info.Version -ne $extension_version) { "$extension-$($info.Version)" } else { "$extension.bak" }
        $saved = Join-Path $ext_dir $name
        Copy-Item -LiteralPath $dll -Destination $saved -Force -ErrorAction Stop
        $backup = $saved
      }
      if ($cached) {
        $from_cache = Enable-CachedExtension $extension $extension_version $stability $cache $dll $backup
      }
      if (!$from_cache) {
        # PhpManager upgrades compatible DLLs at their existing filename.
        if ($exists -and !$info) { Remove-Item -LiteralPath $dll -Force -ErrorAction Stop }
        Install-RequestedExtension $extension $extension_version $stability $explicit
        $message = 'Installed and enabled'
      }
    }

    if ($extension_version) {
      $active = Get-LoadedExtensionVersion $extension
      if (!(Test-ExtensionVersion $active $extension_version $stability)) {
        throw "Expected $extension $extension_version ($stability), loaded '$active'"
      }
      if (!$from_cache -and [IO.File]::Exists($dll)) { Copy-Item -LiteralPath $dll -Destination $cache -Force }
    }
    Add-Log $tick $extension $message
  } catch {
    Write-Verbose "Cannot install ${extension}: $_"
    if ($backup) { Copy-Item -LiteralPath $backup -Destination $dll -Force }
    Add-Log $cross $extension "Could not install $extension on PHP $( $installed.FullVersion )"
  } finally {
    if ($restore_startup_errors) {
      if ($null -eq $startup_errors) {
        Set-PhpIniKey -Key display_startup_errors -Delete -Path $installed.IniPath
      } else {
        Set-PhpIniKey -Key display_startup_errors -Value $startup_errors -Path $installed.IniPath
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
      if ($_ -and !(Get-LoadedExtension $_)) {
        Enable-LocalExtension -Extension $_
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
  $local = Get-LocalExtension $extension
  if (Get-LoadedExtension $extension) {
    if ($local) {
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
  } elseif ($local) {
    Add-Log $tick ":$extension" "Disabled"
  } else {
    Add-Log $tick ":$extension" "Could not find $extension on PHP $($installed.FullVersion)"
  }
}

# Function to disable shared extensions.
Function Disable-AllShared() {
  Get-ExtensionMap
  (Get-Content -LiteralPath $installed.IniPath) | Where-Object {$_ -notmatch '^(zend_)?extension\s*='} | Set-Content -LiteralPath $installed.IniPath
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
