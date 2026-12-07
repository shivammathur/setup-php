Function Add-Upsun() {
  param(
    [Parameter(Mandatory = $true, Position = 0, HelpMessage = 'Upsun CLI version to be installed')]
    [string] $upsun_tag
  )
  $upsun_tag = $upsun_tag -replace '^v', ''
  if($upsun_tag -ne 'latest' -and $upsun_tag -notmatch '^\d+(\.\d+)*$') {
    Add-Log $cross "upsun-cli" "Invalid upsun-cli version: $upsun_tag"
  } elseif(-not([Environment]::Is64BitOperatingSystem)) {
    Add-Log $cross "upsun-cli" "upsun-cli is only available for 64-bit Windows"
  } else {
    $upsun_releases = "https://github.com/upsun/cli/releases"
    $temp_dir = Join-Path ([IO.Path]::GetTempPath()) ([Guid]::NewGuid().ToString())
    try {
      $ErrorActionPreference = 'Stop'
      if ($upsun_tag -eq 'latest') {
        $upsun_tag = (Get-File -Url $upsun_releases/latest).BaseResponse.RequestMessage.RequestUri.Segments[-1] -replace '^v', ''
      }
      $url = "$upsun_releases/download/v$upsun_tag/upsun_${upsun_tag}_windows_amd64.zip"
      New-Item -ItemType Directory -Path $temp_dir > $null
      Get-File -Url $url -OutFile "$temp_dir\upsun.zip"
      Expand-Archive -LiteralPath "$temp_dir\upsun.zip" -DestinationPath $temp_dir
      $reported_version = & "$temp_dir\upsun.exe" --version
      if ($LASTEXITCODE -ne 0 -or $reported_version -ne "Upsun CLI $upsun_tag") {
        throw "Expected upsun-cli $upsun_tag, got $reported_version"
      }
      Move-Item -LiteralPath "$temp_dir\upsun.exe" -Destination "$bin_dir\upsun.exe" -Force
      Copy-Item -LiteralPath "$bin_dir\upsun.exe" -Destination "$bin_dir\upsun-cli.exe" -Force
      Add-ToProfile $current_profile 'upsun\.exe' "New-Alias upsun '$bin_dir\upsun.exe'"
      Add-ToProfile $current_profile 'upsun-cli\.exe' "New-Alias upsun-cli '$bin_dir\upsun-cli.exe'"
    } catch {
      Add-Log $cross "upsun-cli" "Could not setup upsun-cli $upsun_tag"
      return
    } finally {
      if (Test-Path -LiteralPath $temp_dir) {
        Remove-Item -LiteralPath $temp_dir -Recurse -Force
      }
    }
    Add-Log $tick "upsun-cli" "Added upsun-cli $upsun_tag"
  }
}
