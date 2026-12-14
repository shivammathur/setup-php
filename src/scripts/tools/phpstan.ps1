# PIE 1.5 added --suppress-download-url-method for prebuilt binaries.
Function Test-PieBinaries($release) {
  return ($release -as [version]) -ge [version]'1.5.0'
}

# Check the requested version before prefetching PIE and the installed version before using it.
Function Test-PhpStanTurbo {
  Param([string] $release)

  if ($pie_version -and -not (Test-PieBinaries $pie_version)) { return $false }
  if ([version]$version -lt [version]'8.2' -or $version -match $nightly_versions -or $installed.Architecture -ne 'x64') {
    return $false
  }
  if ($release -eq 'latest') {
    return $true
  }
  if ($release -notmatch '^\d+\.\d+\.\d+$') {
    return $false
  }
  $minimum = if ($version -eq '8.2') { '2.3.3' } elseif ([version]$version -ge [version]'8.6') { '2.3.1' } else { '2.2.6' }
  return [version]$release -ge [version]$minimum
}

# Match Turbo to the installed PHAR, including when switching versions.
Function Add-Phpstan {
  Param([string] $release = 'latest', [string] $checksum)

  $asset = if ($release -eq 'latest') { 'latest/download' } else { "download/$release" }
  $url = "https://github.com/phpstan/phpstan/releases/$asset/phpstan.phar"
  $tool_version = $null
  Add-Tool $url phpstan '-V' -Checksum $checksum -InstalledVersion ([ref]$tool_version)
  if ($null -eq $tool_version) { return }

  if (Test-Path "$ext_dir\php_phpstan_turbo.dll") {
    Disable-Extension phpstan_turbo >$null 2>&1
  }
  $message = "Added phpstan $tool_version"
  if (Test-PhpStanTurbo $tool_version) {
    try {
      Add-PieExtension phpstan_turbo "phpstan/turbo:$tool_version" >$null 2>&1
      $message = "Added phpstan and turbo $tool_version"
    } catch {
      Add-Log $cross phpstan "$message but could not install turbo"
      return
    }
  }
  Add-Log $tick phpstan $message
}
