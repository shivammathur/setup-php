# Check the release URL before prefetching PIE and the installed version before using it.
Function Test-PhpStanTurbo {
  Param([string] $release)

  if ([version]$version -lt [version]'8.2' -or $version -match $nightly_versions -or $installed.Architecture -ne 'x64') {
    return $false
  }
  if ($release -match '/releases/latest/download/phpstan\.phar$') {
    return $true
  }
  if ($release -match '/releases/download/([0-9.]+)/phpstan\.phar$') {
    $release = $Matches[1]
  }
  if ($release -notmatch '^\d+\.\d+\.\d+$') {
    return $false
  }
  $minimum = if ($version -eq '8.2') { '2.3.3' } elseif ([version]$version -ge [version]'8.6') { '2.3.1' } else { '2.2.6' }
  return [version]$release -ge [version]$minimum
}
