# Hosted x64 NTS builds. Overlap network requests with PhpManager setup.
Function Start-PhpDownloads([string[]] $ToolUrls) {
  $client = [Net.Http.HttpClient]::new()
  $client.DefaultRequestHeaders.UserAgent.ParseAdd($tool_user_agent)
  $client.Timeout = [TimeSpan]::FromSeconds(15)
  $requests = @{
    Client = $client
    Tools = [hashtable]::new([StringComparer]::Ordinal)
    Bundle = $client.GetByteArrayAsync('https://curl.se/ca/cacert.pem')
    Checksum = $client.GetStringAsync('https://curl.se/ca/cacert.pem.sha256')
  }
  if (!(Test-Path "$bin_dir\PhpManager\PhpManager.psm1" -PathType Leaf)) {
    $requests.Manager = $client.GetByteArrayAsync($php_manager_url)
  }
  foreach ($url in $ToolUrls) {
    $requests.Tools[$url] = $client.GetByteArrayAsync($url)
  }
  # Use file metadata only to decide what to prefetch. Get-Php still
  # determines the actual version and thread safety before installation.
  $current = (Get-Item "$php_dir\php.exe" -ErrorAction SilentlyContinue).VersionInfo
  if ($version -eq 'pre' -or "$($current.FileMajorPart).$($current.FileMinorPart)" -eq $version) {
    if ($env:update -ne 'false') {
      $requests.Releases = $client.GetStringAsync("$php_windows/releases/releases.json")
    }
  } else {
    $requests.Manifest = $client.GetStringAsync("$php_builder/releases/download/php$version/manifest.json")
  }
  return $requests
}

# Resolve the mirror asset before importing PhpManager so the ZIP can
# download while the module is being extracted and loaded.
Function Start-PhpArchive([string] $UpdateVersion) {
  $asset = Get-PhpReleaseAsset -Type php
  $release = $php_manifest.stable.version
  if ($asset -notmatch '^php-(8\.[0-6]\.\d+)-nts-Win32-vs\d+-x64\.zip$' -or
      $Matches[1] -ne $release -or !$release.StartsWith("$version.") -or
      ($UpdateVersion -and $release -ne $UpdateVersion)) {
    throw 'Unexpected Windows PHP release'
  }
  $downloads.Archive = $downloads.Client.GetByteArrayAsync("$php_builder/releases/download/php$version/$asset")
}

# Keep the installed release if it is current. Check the upstream release
# index so that a lagging mirror cannot suppress a patch update.
Function Update-HostedPhp {
  if ($installed.FullVersion -notmatch '^\d+\.\d+\.\d+$' -or $installed.Architecture -ne 'x64') {
    throw 'Unsupported installed build'
  }
  if (!$downloads.Releases) {
    $downloads.Releases = $downloads.Client.GetStringAsync("$php_windows/releases/releases.json")
  }
  $releases = $downloads.Releases.GetAwaiter().GetResult() | ConvertFrom-Json
  $latest = $releases.$version.version
  if ($latest -notmatch '^\d+\.\d+\.\d+$') { throw 'Missing release version' }
  if ([version]$installed.FullVersion -ge [version]$latest) { return }
  Start-PhpArchive $latest
  Install-PhpFromCache -Update
}

# Extract once on the destination volume. Probe php.exe before replacing
# files, and merge the tree to preserve cached extensions and PhpManager.
Function Install-HostedPhp([string] $Archive, [string] $Release) {
  $stage = Join-Path $php_dir ([IO.Path]::GetRandomFileName())
  try {
    [IO.Compression.ZipFile]::ExtractToDirectory($Archive, $stage)
    $actual = & "$stage\php.exe" -n -r 'echo PHP_VERSION, " ", PHP_INT_SIZE, " ", (int) PHP_ZTS;'
    if ($LASTEXITCODE -ne 0 -or $actual -isnot [string] -or $actual -ne "$Release 8 0") {
      throw "Could not run PHP $Release NTS x64"
    }
    foreach ($directory in [IO.Directory]::EnumerateDirectories($stage, '*', 'AllDirectories')) {
      [void][IO.Directory]::CreateDirectory($php_dir + $directory.Substring($stage.Length))
    }
    foreach ($file in [IO.Directory]::EnumerateFiles($stage, '*', 'AllDirectories')) {
      [IO.File]::Move($file, $php_dir + $file.Substring($stage.Length), $true)
    }
  } finally {
    if ([IO.Directory]::Exists($stage)) { [IO.Directory]::Delete($stage, $true) }
  }
}

# Both downloads must succeed and match before replacing the CA bundle.
Function Save-PhpCAInfo {
  $bytes = $downloads.Bundle.GetAwaiter().GetResult()
  $checksum = $downloads.Checksum.GetAwaiter().GetResult()
  $actual = [Convert]::ToHexString([Security.Cryptography.SHA256]::HashData($bytes))
  if ($checksum -notmatch "^$actual(\s|$)") { throw 'CA bundle checksum mismatch' }
  $path = "$php_dir\ssl\cacert.pem"
  [void][IO.Directory]::CreateDirectory("$php_dir\ssl")
  [IO.File]::WriteAllBytes($path, $bytes)
  return $path
}
