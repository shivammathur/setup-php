# Function to install Imagick and its legacy ImageMagick dependencies.
Function Add-Imagick() {
  Param (
    [Parameter(Position = 0, Mandatory = $true)]
    [ValidateNotNull()]
    [string]
    $extension
  )
  try {
    if ($installed.VCVersion -eq 9) {
      $vcList = Get-VcList -Export All | Where-Object { $_.Release -eq '2008' -and $_.Architecture -eq $arch }
      $vcList | Save-VcRedist -Path $env:RUNNER_TEMP > $null
      $vcList | Install-VcRedist -Path $env:RUNNER_TEMP > $null
    }

    $params = @{ Extension = 'imagick' }
    $requested_version = $extension -replace '^imagick-?', ''
    if ($requested_version -match '^\d') {
      $params['extension_version'] = $requested_version -replace '[a-zA-Z].*$', ''
      $stability = $requested_version.Substring($params['extension_version'].Length) -replace '\d+$', ''
      if ($stability -ne '') {
        $params['Stability'] = $stability.Replace('preview', 'devel')
      }
    } elseif ($requested_version -ne '' -and $requested_version -ne 'stable') {
      $params['Stability'] = $requested_version
    }
    $restore_enabled = $false
    if ($params.Count -gt 1 -and (Test-Path "$ext_dir\php_imagick.dll")) {
      $restore_enabled = (Get-PhpExtension -Path $php_dir | Where-Object { $_.Handle -eq 'imagick' }).State -eq 'Enabled'
      if ($restore_enabled) {
        # PhpManager inspects PHP while the old DLL is moved aside for replacement.
        Disable-PhpExtension -Extension imagick -Path $php_dir
      }
    }
    $fail_fast = $env:fail_fast
    try {
      $env:fail_fast = 'true'
      Add-Extension @params > $null
    } finally {
      $env:fail_fast = $fail_fast
      if ($restore_enabled) {
        Enable-PhpExtension -Extension imagick -Path $php_dir
      }
    }

    $magick = php -r 'if (!extension_loaded("imagick")) { exit(1); } $version = Imagick::getVersion(); echo $version["versionString"];'
    if ($LASTEXITCODE -ne 0 -or $magick -notmatch 'ImageMagick (\d+\.\d+\.\d+-\d+)') {
      throw 'Could not determine the ImageMagick version'
    }
    $dependency = "ImageMagick-$($Matches[1])-vc$($installed.VCVersion)-$arch"
    $dependency_dir = "$env:RUNNER_TEMP\$dependency"
    if (-not (Test-Path "$dependency_dir\bin\IM_MOD_RL_png_.dll")) {
      $base_url = 'https://downloads.php.net/~windows/pecl/deps'
      Get-File -Url "$base_url/archives/$dependency.zip" -FallbackUrl "$base_url/$dependency.zip" -OutFile "$dependency_dir.zip"
      Expand-Archive -Path "$dependency_dir.zip" -DestinationPath $dependency_dir -Force
    }
    $deps_dir = "$ext_dir\imagick-vc$($installed.VCVersion)-$arch"
    Copy-Item "$dependency_dir\bin\*.dll" $deps_dir -Force
    Set-ExtensionPrerequisites imagick
    Add-ExtensionLog imagick 'Installed and enabled'
  } catch {
    Add-Log $cross $extension "Could not install $extension on PHP $($installed.FullVersion)"
  }
}
