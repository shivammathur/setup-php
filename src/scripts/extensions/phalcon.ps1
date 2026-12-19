# Function to get the url of the phalcon release asset.
Function Get-PhalconReleaseAssetUrl() {
  Param (
    [Parameter(Position = 0, Mandatory = $true)]
    [ValidateNotNull()]
    [string]
    $Semver
  )
  $domain = 'https://api.github.com/repos'
  $releases = 'phalcon/cphalcon/releases'
  $match = $null
  if($extension_version -match '[3-4]') {
    $nts = if (!$installed.ThreadSafe) { "_nts" } else { "" }
    try {
      $match = (Invoke-RestMethod -Uri "$domain/$releases/tags/v$Semver").assets | Select-String -Pattern "browser_download_url=.*(phalcon_${arch}_.*_php${version}_${extension_version}.*[0-9]${nts}.zip)"
    } catch { }
    if($null -eq $match) {
      try {
        $match = (Get-File -Url "$github/$releases/expanded_assets/v$Semver").Links.href | Select-String -Pattern "(phalcon_${arch}_.*_php${version}_${extension_version}.*[0-9]${nts}.zip)"
      } catch { }
    }
  }
  if($NULL -ne $match) {
    return "$github/$releases/download/v$Semver/$($match.Matches[0].Groups[1].Value)"
  }
  return false;
}

# Function to add phalcon using GitHub releases.
Function Add-PhalconFromGitHub() {
  Param (
    [Parameter(Position = 0, Mandatory = $true)]
    [ValidateNotNull()]
    [string]
    $Semver
  )
  $zip_url = Get-PhalconReleaseAssetUrl $Semver
  if($zip_url) {
    $archive = Join-Path $env:RUNNER_TOOL_CACHE 'phalcon.zip'
    Get-File -Url $zip_url -OutFile $archive
    if (!(Install-ExtensionArchive phalcon $archive)) {
      throw "Unexpected Phalcon release archive"
    }
  } else {
    throw "Unable to get Phalcon release from the GitHub release"
  }
}

# Function to get phalcon semver.
Function Get-PhalconSemver() {
  if($extension_version -eq '3') {
    return '3.4.5'
  } elseif (($extension_version -eq '4') -and ($version -eq '7.2')) {
    return '4.1.0'
  } elseif (($extension_version -eq '5') -and ($version -eq '7.4')) {
    return '5.4.0'
  } elseif (($extension_version -eq '5') -and ($version -eq '8.0')) {
    return '5.10.0'
  }
  return Get-PeclPackageVersion phalcon $extension_version stable stable | Select-Object -First 1
}

# Function to install phalcon
Function Add-PhalconHelper() {
  $semver = Get-PhalconSemver
  if ($extension_version -match '[3-4]') {
    Add-PhalconFromGitHub $semver
  } else {
    Add-Extension -Extension phalcon -Stability stable -Extension_version $semver
  }
}

# Function to add phalcon
Function Add-Phalcon() {
  Param (
    [Parameter(Position = 0, Mandatory = $true)]
    [ValidateNotNull()]
    [ValidateSet('phalcon3', 'phalcon4', 'phalcon5')]
    [string]
    $extension
  )
  try {
    $status = 'Enabled'
    $extension_version = $extension.substring($extension.Length - 1)

    if($extension_version -eq '4') {
      if (Test-Path $ext_dir\php_psr.dll) {
        Enable-LocalExtension -Extension psr
      } else {
        Install-Phpextension -Extension psr -MinimumStability stable -Path $php_dir
      }
    }

    if(Test-Path $ext_dir\php_phalcon.dll) {
      $phalcon = Get-ExtensionInfo "$ext_dir\php_phalcon.dll" phalcon
      if($phalcon -and $phalcon.Version[0] -eq $extension_version) {
        Enable-LocalExtension -Extension phalcon -Info $phalcon
      } else {
        $status = 'Installed and enabled'
        Remove-Item $ext_dir\php_phalcon.dll
        Add-PhalconHelper
      }
    } else {
      $status = 'Installed and enabled'
      Add-PhalconHelper
    }
    Add-Log $tick $extension $status
  } catch [Exception] {
    Add-Log $cross $extension "Could not install $extension on PHP $($installed.FullVersion)"
  }
}
