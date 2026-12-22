# Check the requested version before prefetching PIE and the installed version before using it.
Function Test-PhpstanPie {
  Param([string] $release)

  if ([version]$version -lt [version]'8.2' -or $context.Nightly -or $installed.Architecture -ne 'x64') {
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

# GitHub can have the matching release before Packagist lists it for PIE.
Function Add-PhpstanTurboFromGithub {
  Param([string] $release)

  $thread = if ($installed.ThreadSafe) { 'ts' } else { 'nts' }
  $asset = "php_phpstan_turbo-$release-$version-$thread-vs$($installed.VCVersion)-x86_64"
  $archive = [IO.Path]::GetTempFileName()
  try {
    Get-File -Url "$github/phpstan/turbo-ext/releases/download/$release/$asset.zip" -OutFile $archive
    $zip = [IO.Compression.ZipFile]::OpenRead($archive)
    [IO.Compression.ZipFileExtensions]::ExtractToFile($zip.GetEntry("$asset.dll"), "$ext_dir\php_phpstan_turbo.dll", $true)
    Enable-LocalExtension -Extension phpstan_turbo
  } finally {
    if ($zip) { $zip.Dispose() }
    [IO.File]::Delete($archive)
  }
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
      try {
        Add-PieExtension phpstan_turbo "phpstan/turbo:$tool_version" >$null 2>&1
      } catch {
        Add-PhpstanTurboFromGithub $tool_version
      }
      $message = "Added phpstan and turbo $tool_version"
    } catch {
      Add-Log $cross phpstan "$message but could not install turbo"
      return
    }
  }
  Add-Log $tick phpstan $message
}
