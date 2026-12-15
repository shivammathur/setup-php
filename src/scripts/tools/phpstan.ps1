# Check the requested version before prefetching PIE and the installed version before using it.
Function Test-PhpstanPie {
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

# Match Turbo to the installed PHAR, including when switching versions.
Function Add-Phpstan {
  Param([string] $tool_version, [bool] $use_pie)

  if (Test-Path "$ext_dir\php_phpstan_turbo.dll") {
    Disable-Extension phpstan_turbo >$null 2>&1
  }
  $message = "Added phpstan $tool_version"
  if ($use_pie) {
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
