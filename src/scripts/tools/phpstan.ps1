# Check the requested version before prefetching PIE and the installed version before using it.
Function Test-PhpStanTurbo {
  Param([string] $release)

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

# Download PIE alongside the PHAR, but only install it after verifying PHPStan.
Function Add-Phpstan {
  Param([string] $release = 'latest', [string] $checksum)

  $asset = if ($release -eq 'latest') { 'latest/download' } else { "download/$release" }
  $url = "https://github.com/phpstan/phpstan/releases/$asset/phpstan.phar"
  $pie_client = $null
  $pie_bytes = $null
  $tool_version = $null
  try {
    if (-not (Test-Path "$bin_dir\pie" -PathType Leaf) -and (Test-PhpStanTurbo $release)) {
      $pie_client = [Net.Http.HttpClient]::new()
      $pie_client.DefaultRequestHeaders.UserAgent.ParseAdd($tool_user_agent)
      $pie_download = $pie_client.GetByteArrayAsync($pie_url)
    }
    Add-Tool $url phpstan '-V' -Checksum $checksum -InstalledVersion ([ref]$tool_version)
    if ($null -eq $tool_version) { return }
    if ($pie_client) {
      try {
        $pie_bytes = $pie_download.GetAwaiter().GetResult()
      } catch {
        # Add-PieExtension will retry with the regular download and release fallback.
      }
    }
  } finally {
    if ($pie_client) { $pie_client.Dispose() }
  }

  $message = "Added phpstan $tool_version"
  if (Test-PhpStanTurbo $tool_version) {
    try {
      Add-PieExtension phpstan_turbo "phpstan/turbo:$tool_version" $pie_bytes >$null 2>&1
      $message = "Added phpstan and turbo $tool_version"
    } catch {
      Add-Log $cross phpstan "$message but could not install turbo"
      return
    }
  }
  Add-Log $tick phpstan $message
}
