BeforeAll {
  $src = Join-Path $PSScriptRoot '../src'
  $cmdlets = Get-ChildItem "$src/scripts/win32" -Recurse -Filter '*.ps1' -File
  foreach ($file in $cmdlets) {
    . $file.FullName
  }
  . "$src/scripts/extensions/add_extensions.ps1"

  # Stub PhpManager so the same tests run without a Windows PHP installation.
  function Get-Php($Path) { throw 'Unexpected PHP probe' }
  function Update-Php($Path) { throw 'Unexpected PHP update' }
  function Get-PhpExtension($Path) { throw 'Unexpected DLL probe' }
  function Install-PhpExtension($Extension, $Version, $Path, $AdditionalFilesPath, $MinimumStability, $MaximumStability, $NoDependencies) {
    throw 'Unexpected extension installation'
  }
  function Get-PhpIniKey($Key, $Path) { 'Off' }
}

Describe 'Windows cmdlets' {
  It 'defines exactly one uniquely named function per file without running other statements' {
    $names = @{}
    foreach ($file in $cmdlets) {
      $errors = $null
      $ast = [Management.Automation.Language.Parser]::ParseFile($file.FullName, [ref]$null, [ref]$errors)
      $errors | Should -BeNullOrEmpty
      $ast.EndBlock.Statements.Count | Should -Be 1 -Because $file.Name
      $ast.EndBlock.Statements[0].Name | Should -BeExactly $file.BaseName
      $names.Add($file.BaseName, $true)
    }
  }

  It 'registers a module path with spaces in the profile only once' {
    $path = Join-Path $TestDrive 'profile.ps1'
    Set-Content $path ''
    $module = 'C:\tools (test)\Example.psm1'
    $import = "Import-Module '$module'"
    Add-ToProfile $path ([regex]::Escape($module)) $import
    Add-ToProfile $path ([regex]::Escape($module)) $import
    @(Get-Content $path | Where-Object { $_ -eq $import }).Count | Should -Be 1
  }

  It 'persists the PATH reader without writing to the profile again when it is loaded' {
    $before = $env:Path
    $githubPath = $env:GITHUB_PATH
    $current_profile = Join-Path $TestDrive 'setup.ps1'
    Set-Content $current_profile ''
    Mock Get-ItemProperty { @{ Path = 'existing;' } }
    Mock Set-ItemProperty {}
    try {
      $env:GITHUB_PATH = $null
      Add-Path 'new' -Force
      $saved = Get-Content $current_profile -Raw
      $env:Path = 'placeholder'
      . $current_profile
      $env:Path | Should -BeExactly (Get-PathFromRegistry)
      Get-Content $current_profile -Raw | Should -BeExactly $saved
    } finally {
      $env:Path = $before
      $env:GITHUB_PATH = $githubPath
    }
  }

  It 'reads PATH without changing the environment or writing a profile' {
    Mock Add-ToProfile {}
    $before = $env:Path
    Get-PathFromRegistry | Should -BeOfType [string]
    $env:Path | Should -BeExactly $before
    Should -Invoke Add-ToProfile -Times 0
  }

  It 'installs PhpManager without consuming the PHP manifest or starting a PHP download' {
    $context = New-PhpContext $src '8.4' production
    $context.Downloads = @{
      Manifest = [Threading.Tasks.Task]::FromResult('{"stable":{"version":"8.4.2"}}')
      PhpManager = [Threading.Tasks.Task]::FromResult([byte[]](1,2))
    }
    Mock Install-PSPackage {}
    Mock Start-PhpArchive {}
    Install-PhpManager $context
    Should -Invoke Install-PSPackage -Exactly -Times 1 -ParameterFilter {
      $package -eq 'PhpManager' -and $Download -eq $context.Downloads.PhpManager
    }
    Should -Invoke Start-PhpArchive -Times 0
    $context.Manifest | Should -BeNullOrEmpty
  }
}

Describe 'Windows installation' {
  BeforeEach {
    $context = New-PhpContext $src '8.4' production
    $context.PhpDir = $TestDrive
    $context.ExtDir = Join-Path $TestDrive 'ext'
    $context.Debug = $context.ThreadSafe = $context.Update = $false
    $php = @{ MajorMinorVersion = $context.Version; Architecture = $context.Architecture; ThreadSafe = $false }
  }

  It 'distinguishes reuse, update and a different build' {
    Resolve-PhpInstallation $context $php | Should -Be Reuse
    $context.Update = $true
    Resolve-PhpInstallation $context $php | Should -Be Update
    $context.ThreadSafe = $true
    Resolve-PhpInstallation $context $php | Should -Be Install
    $context.Nightly = $true
    Resolve-PhpInstallation $context $null | Should -Be Nightly
  }

  It 'keeps the installed architecture for pre-installed PHP' {
    $context.Version = 'pre'
    $php.Architecture = 'x86'
    Resolve-PhpInstallation $context $php | Should -Be Reuse
    $context.Architecture | Should -Be x86
    $context.Version | Should -Be $php.MajorMinorVersion
  }

  It 'preserves the existing architecture when <plan> is requested on a persistent runner' -ForEach @(
    @{ plan = 'Reuse'; update = $false }
    @{ plan = 'Update'; update = $true }
  ) {
    $context.SelfHosted = $true
    $context.Update = $update
    $context.Architecture = 'x64'
    $context.Downloads = @{
      Architecture = $context.Architecture
      Releases = [Threading.Tasks.Task]::FromResult('{"8.4":{"version":"8.4.2"}}')
    }
    $php.FullVersion = '8.4.1'
    $context.Manifest = @{stable = @{version = '8.4.2'}}
    $php.Architecture = 'x86'
    Resolve-PhpInstallation $context $php | Should -Be $plan
    $context.Architecture | Should -Be x86
    $context.Downloads.Releases | Should -Not -BeNullOrEmpty
    if ($update) {
      Mock Install-PhpFromCache {}
      Mock Update-Php {}
      Update-PhpBuild $context $php
      Should -Invoke Update-Php -Exactly -Times 1
      Should -Invoke Install-PhpFromCache -Times 0
    }
  }

  It 'maps the <bits>-bit PHP probe to the PhpManager architecture <architecture>' -ForEach @(
    @{ bits = 32; architecture = 'x86' }
    @{ bits = 64; architecture = 'x64' }
  ) {
    function fixture\php.exe {
      $global:LASTEXITCODE = 0
      "8.4.1 $bits 0"
    }
    $build = Get-PhpBuildInfo $context -Path fixture
    $build.Architecture | Should -BeExactly $architecture
    $build.MajorMinorVersion | Should -Be '8.4'
    $build.ThreadSafe | Should -BeFalse
  }

  It 'leaves the INI in place during build detection even if the PHP probe fails' {
    Set-Content "$TestDrive/php.exe" ''
    Set-Content "$TestDrive/php.ini" 'previous'
    Mock Get-PhpBuildInfo { throw 'unrecognized executable' }
    Mock Get-Php { Get-Content "$Path/php.ini" -ErrorAction Stop }
    Get-InstalledPhp $context | Should -Be previous
    Should -Invoke Get-PhpBuildInfo -Exactly -Times 1
    Should -Invoke Get-Php -Exactly -Times 1
    Get-Content "$TestDrive/php.ini" | Should -Be previous
  }

  It 'initializes the production INI only on a fresh install and preserves custom values on reuse' {
    Set-Content "$TestDrive/php.ini-production" '; template'
    Set-Content "$TestDrive/php.ini" '; old version'
    Add-PhpConfig $context -Fresh
    $settings = Get-Content "$TestDrive/php.ini"
    $settings | Should -Contain '; template'
    $settings | Should -Not -Contain '; old version'
    $settings | Should -Contain 'default_charset=UTF-8'
    Add-Content "$TestDrive/php.ini" 'custom=on'
    Add-PhpConfig $context
    Get-Content "$TestDrive/php.ini" | Should -Contain 'custom=on'
  }

  It 'uses the selected INI without changing the source templates' {
    $before = (Get-FileHash "$src/configs/ini/php.ini").Hash
    $context.Ini = 'none'
    Set-Content "$TestDrive/php.ini" 'old setting'
    Add-PhpConfig $context
    $settings = Get-Content "$TestDrive/php.ini"
    $settings | Should -Contain "extension_dir=$($context.ExtDir)"
    $settings | Should -Not -Contain 'old setting'
    (Get-FileHash "$src/configs/ini/php.ini").Hash | Should -Be $before
  }

  It 'reads a prefetched manifest without another request or a hidden write to the context' {
    Mock Invoke-RestMethod { throw 'unexpected request' }
    $task = [Threading.Tasks.Task]::FromResult('{"stable":{"version":"8.4.2"}}')
    $manifest = Get-PhpReleaseManifest $context -Download $task
    $manifest.stable.version | Should -Be '8.4.2'
    $context.Manifest | Should -BeNullOrEmpty
    Should -Invoke Invoke-RestMethod -Times 0
  }

  It 'rejects an archive for a different release before downloading it' {
    $context.Architecture = 'x64'
    $context.Manifest = @{stable = @{version = '8.4.1'; php = @{nts = @{x64 = 'php-8.4.2-nts-Win32-vs17-x64.zip'}}}}
    { Start-PhpArchive $context } | Should -Throw '*Unexpected Windows PHP release*'
  }

  It 'checks official patch availability before using the mirror for <scenario>' -ForEach @(
    @{ scenario = 'a current install'; current = '8.4.2'; latest = '8.4.2'; mirror = '8.4.2'; direct = 0; fallback = 0 }
    @{ scenario = 'a newer install'; current = '8.4.3'; latest = '8.4.2'; mirror = '8.4.2'; direct = 0; fallback = 0 }
    @{ scenario = 'a matching update'; current = '8.4.1'; latest = '8.4.2'; mirror = '8.4.2'; direct = 1; fallback = 0 }
    @{ scenario = 'a stale mirror'; current = '8.4.1'; latest = '8.4.2'; mirror = '8.4.1'; direct = 0; fallback = 1 }
    @{ scenario = 'invalid metadata'; current = '8.4.1'; latest = '8.5.1'; mirror = '8.5.1'; direct = 0; fallback = 1 }
  ) {
    $php.FullVersion = $current
    $context.Manifest = @{stable = @{version = $mirror}}
    $json = @{$context.Version = @{version = $latest}} | ConvertTo-Json
    $context.Downloads = @{Architecture = $context.Architecture; Releases = [Threading.Tasks.Task]::FromResult($json)}
    Mock Install-PhpFromCache {}
    Mock Update-Php {}
    Update-PhpBuild $context $php
    Should -Invoke Install-PhpFromCache -Exactly -Times $direct -ParameterFilter { $Update }
    Should -Invoke Update-Php -Exactly -Times $fallback
  }

  It 'preserves php.ini on a direct patch update' {
    $context.Downloads = @{Archive = [Threading.Tasks.Task]::FromResult([byte[]](1,2,3))}
    $context.Manifest = @{stable = @{version = '8.4.2'}}
    Set-Content "$TestDrive/php.ini" 'custom'
    Set-Content "$TestDrive/php.ini-production" 'production'
    Mock Get-PhpReleaseAsset { 'release.zip' }
    Mock Install-PhpArchive {}
    Install-PhpFromCache $context -Update
    Get-Content "$TestDrive/php.ini" | Should -Be 'custom'
    Should -Invoke Install-PhpArchive -Times 1 -Exactly -ParameterFilter { $Update }
  }

  It 'commits or rolls back a real patch archive (blocked = <blocked>)' -ForEach @(
    @{ blocked = $true }
    @{ blocked = $false }
  ) {
    $build = Join-Path $TestDrive "build-$blocked"
    $destination = Join-Path $TestDrive "runtime-$blocked"
    New-Item -Type Directory -Path "$build/ext","$destination/ext" -Force | Out-Null
    Set-Content "$build/php.exe" 'new'
    Set-Content "$build/new.txt" 'new file'
    Set-Content "$build/ext/sample.dll" 'new extension'
    Set-Content "$destination/php.exe" 'old'
    Set-Content "$destination/php.ini" 'custom'
    if ($blocked) { New-Item "$destination/ext/sample.dll" -Type Directory | Out-Null }
    $archive = Join-Path $TestDrive "patch-$blocked.zip"
    [IO.Compression.ZipFile]::CreateFromDirectory($build, $archive)
    $context.PhpDir = $destination
    $context.Downloads = @{
      Architecture = $context.Architecture
      Releases = [Threading.Tasks.Task]::FromResult('{"8.4":{"version":"8.4.2"}}')
      Archive = [Threading.Tasks.Task]::FromResult([IO.File]::ReadAllBytes($archive))
    }
    $context.Manifest = @{stable = @{version = '8.4.2'}}
    $php.FullVersion = '8.4.1'
    Mock Get-PhpReleaseAsset { 'release.zip' }
    Mock Get-PhpBuildInfo { @{FullVersion='8.4.2'; Architecture=$context.Architecture; ThreadSafe=$false} }
    Mock Update-Php {}
    if ($blocked) {
      { Update-PhpBuild $context $php } | Should -Throw
      Get-Content "$destination/php.exe" | Should -Be old
      "$destination/new.txt" | Should -Not -Exist
    } else {
      Update-PhpBuild $context $php
      Get-Content "$destination/php.exe" | Should -Be new
      Get-Content "$destination/ext/sample.dll" | Should -Be 'new extension'
    }
    Get-Content "$destination/php.ini" | Should -Be custom
    Should -Invoke Update-Php -Exactly -Times 0
  }

  It 'only uses a prefetched CA bundle when the checksum is valid (<valid>)' -ForEach @(
    @{ valid = $true }
    @{ valid = $false }
  ) {
    $context.Config.caFile = 'test-ca.pem'
    $caPath = Join-Path $TestDrive $context.Config.caFile
    [IO.File]::WriteAllText($caPath, 'previous')
    $bytes = [Text.Encoding]::ASCII.GetBytes('new')
    $digest = [Convert]::ToHexString([Security.Cryptography.SHA256]::HashData($bytes))
    if (!$valid) { $digest = 'wrong' }
    $context.Downloads = @{CA = @{
      Bundle = [Threading.Tasks.Task]::FromResult($bytes)
      Checksum = [Threading.Tasks.Task]::FromResult("$digest  test-ca.pem")
      Algorithm = 'SHA256'
    }}
    $context.Ini = 'none'
    $verified = Receive-PhpCAInfo $context
    Add-PhpConfig $context -CAPath $verified
    $ini = Get-Content "$TestDrive/php.ini"
    if ($valid) {
      [IO.File]::ReadAllText($caPath) | Should -Be 'new'
      $ini | Should -Contain "curl.cainfo=$caPath"
      $ini | Should -Contain "openssl.cafile=$caPath"
    } else {
      [IO.File]::ReadAllText($caPath) | Should -Be 'previous'
      $verified | Should -BeNullOrEmpty
      $ini | Should -Not -Contain "curl.cainfo=$caPath"
    }
  }
}

Describe 'Targeted Windows extension activation' {
  BeforeEach {
    $php_dir = $TestDrive
    $ext_dir = (New-Item (Join-Path $TestDrive ([IO.Path]::GetRandomFileName())) -ItemType Directory -ErrorAction Stop).FullName
    $ini = Join-Path $php_dir 'php.ini'
    [IO.File]::WriteAllText($ini, "; settings`r`n")
    $version = '8.4'
    $arch = 'x64'
    $context = New-PhpContext $src $version production
    $installed = @{ Architecture = $arch; ApiVersion = 42; ThreadSafe = $false; FullVersion = '8.4.1'; VCVersion = 17; IniPath = $ini }
    $tick, $cross = 'ok', 'failed'
    Mock Add-Log { if ($mark -eq 'failed') { throw $message } }
    Mock Enable-ExtensionDependencies {}
    Mock Install-PhpExtension {}
    Mock Get-LoadedExtensionVersion {
      if (Get-LoadedExtension $Name) { '1.2.3' }
    }
    Mock Get-PhpExtension {
      $name = [IO.Path]::GetFileNameWithoutExtension($Path) -replace '^php_|\d+$', ''
      $type = if ($name -eq 'engine') { 'Zend' } else { 'Php' }
      $api = if ((Get-Content -LiteralPath $Path) -eq 'stale') { 41 } else { 42 }
      [pscustomobject]@{Name = $name; Handle = $name; Filename = $Path; Architecture = $arch; ApiVersion = $api
        Type = $type; ThreadSafe = $false; Version = '1.2.3'}
    }
    Mock Get-LoadedExtension {
      foreach ($item in $Name) {
        if ($item -eq 'builtin' -or (Select-String -Path $ini -Pattern "php_${item}\d*\.dll" -Quiet)) { $item }
      }
    }
  }

  It 'only inspects the requested DLL and writes the <directive> directive once' -ForEach @(
    @{ moduleName = 'sample'; directive = 'extension' }
    @{ moduleName = 'engine'; directive = 'zend_extension' }
  ) {
    $dll = Join-Path $ext_dir "php_$moduleName.dll"
    Set-Content $dll 'current'
    Set-Content "$ext_dir/php_unrelated.dll" 'unrelated'
    Add-Extension $moduleName
    Add-Extension $moduleName
    @(Get-Content $ini | Where-Object { $_ -match 'extension=' }) | Should -Be @("$directive=$dll")
    Should -Invoke Get-PhpExtension -Times 0 -ParameterFilter { $Path -ne $dll }
    Should -Invoke Install-PhpExtension -Times 0
  }

  It 'finds a versioned DLL when the exact filename targets another PHP API' {
    Set-Content "$ext_dir/php_sample.dll" 'stale'
    Set-Content "$ext_dir/php_sample2.dll" 'current'
    Set-Content "$ext_dir/php_sample_extra.dll" 'unrelated'
    Add-Extension sample
    Get-Content $ini | Should -Contain "extension=$(Join-Path $ext_dir 'php_sample2.dll')"
    Should -Invoke Get-PhpExtension -Times 2 -Exactly
    Should -Invoke Install-PhpExtension -Times 0
  }

  It 'enables an unprefixed DLL in the active CLI INI only' {
    $base = $ini
    $ini = $installed.IniPath = Join-Path $TestDrive 'php-cli.ini'
    Set-Content $ini '; cli'
    $dll = Join-Path $ext_dir 'sample.dll'
    Set-Content $dll 'current'
    Mock Get-LoadedExtension { if (Select-String -Path $ini -Pattern 'extension=.*sample.dll' -Quiet) { 'sample' } }
    Add-Extension sample
    Get-Content $ini | Should -Contain "extension=$dll"
    Get-Content $base | Should -Be '; settings'
    Should -Invoke Install-PhpExtension -Exactly -Times 0
    Should -Invoke Get-PhpExtension -Exactly -Times 1 -ParameterFilter { $Path -eq $dll }
  }

  It 'rejects an incompatible default DLL but skips an absent one' {
    Enable-LocalExtension sample -IfAvailable
    Set-Content "$ext_dir/php_sample.dll" 'stale'
    { Enable-LocalExtension sample -IfAvailable } | Should -Throw '*No compatible DLL*'
    Mock Get-PhpExtension { throw 'unreadable' }
    { Enable-LocalExtension sample -IfAvailable } | Should -Throw '*No compatible DLL*'
  }

  It 'only removes stale built-in DLLs from the managed directory in a separate cleanup step' {
    $context.PhpDir = $TestDrive
    $context.Config.optionalExtensions = @('builtin', 'sample')
    $managed = New-Item -Path "$TestDrive/ext" -ItemType Directory -Force
    foreach ($path in $ext_dir, $managed.FullName) {
      Set-Content "$path/php_builtin.dll" 'old'
      Set-Content "$path/php_sample.dll" 'current'
      $context.ExtDir = $path
      Enable-LocalExtension builtin -IfAvailable
      "$path/php_builtin.dll" | Should -Exist
      Remove-StaleExtensionDll $context
      "$path/php_sample.dll" | Should -Exist
    }
    "$ext_dir/php_builtin.dll" | Should -Exist
    "$managed/php_builtin.dll" | Should -Not -Exist
    Should -Invoke Get-PhpExtension -Times 0
  }

  It 'does not let an active extension bypass a pin or accept an unsuccessful install' {
    Set-Content "$ext_dir/sample.dll" 'current'
    Mock Get-LoadedExtensionVersion { '1.2.3' }
    Add-Extension sample stable '1.2.3'
    Should -Invoke Get-PhpExtension -Times 0
    Should -Invoke Install-PhpExtension -Times 0
    { Add-Extension sample stable '1.0.0' } | Should -Throw '*Could not install*'
    Should -Invoke Install-PhpExtension -Exactly -Times 1 -ParameterFilter { $Version -eq '1.0.0' }
    Get-Content "$ext_dir/sample.dll" | Should -Be current
  }

  It 'checks a pin even for an active module outside the extension directory' {
    Mock Get-LoadedExtension { if (!$NoIni) { 'sample' } }
    Mock Get-LoadedExtensionVersion { '2.0.0' }
    { Add-Extension sample stable '1.0.0' } | Should -Throw '*Could not install*'
    Should -Invoke Install-PhpExtension -Exactly -Times 1 -ParameterFilter { $Version -eq '1.0.0' }
  }

  It 'uses a matching prerelease cache without network access and checks the release channel' {
    Set-Content "$ext_dir/sample-1.2.3" 'cached'
    Mock Get-PhpExtension {
      @{ Name='sample'; Handle='sample'; Filename=$Path; Architecture=$arch; ApiVersion=42; ThreadSafe=$false; Version='1.2.3beta1' }
    }
    Mock Get-LoadedExtensionVersion { if (Get-LoadedExtension $Name) { '1.2.3beta1' } }
    Add-Extension sample beta '1.2.3'
    Should -Invoke Install-PhpExtension -Times 0
    Get-Content "$ext_dir/php_sample.dll" | Should -Be cached
    Test-ExtensionVersion '1.2.3beta1' '1.2.3' stable | Should -BeFalse
    Test-ExtensionVersion '1.2.30beta1' '1.2.3' beta | Should -BeFalse
    Test-ExtensionVersion '1.2.3' '1.2' stable | Should -BeTrue
  }

  Context 'Fresh extension archives' {
    BeforeAll {
      function Get-PeclPackageVersion($Handle, $MinimumStability) { '1.2.3' }
      function Get-PeclArchiveUrl($PackageHandle, $PackageVersion, $PhpVersion, $MinimumStability) { 'package.zip' }
      function Get-FileFromUrlOrCache($Url) { $archive, $keepArchive }
    }

    BeforeEach {
      $archive = Join-Path $ext_dir 'package.zip'
      $dll = Join-Path $ext_dir 'php_sample.dll'
      $keepArchive = $true
      $package = New-Item (Join-Path $ext_dir 'package') -ItemType Directory
      Set-Content (Join-Path $package 'php_sample.dll') 'current'
      Mock Get-Module { @{ ExportedFunctions = @{ 'Get-CustomExtension' = $true } } } -ParameterFilter { $Name -eq 'PhpManager' }
      Mock Get-PeclPackageVersion { '1.2.3', '1.2.2' }
      Mock Get-PeclArchiveUrl { 'package.zip' }
    }

    It 'uses the matching release, inspects only its DLL and preserves the download cache' {
      [IO.Compression.ZipFile]::CreateFromDirectory($package, $archive)
      Add-Extension sample
      Get-Content $ini | Should -Contain "extension=$dll"
      $archive | Should -Exist
      Should -Invoke Get-PeclArchiveUrl -Times 1 -Exactly -ParameterFilter {
        $PackageHandle -eq 'sample' -and $PackageVersion -eq '1.2.3' -and $MinimumStability -eq 'snapshot'
      }
      Should -Invoke Get-PhpExtension -Times 1 -Exactly -ParameterFilter { $Path -eq $dll }
      Should -Invoke Install-PhpExtension -Times 0
    }

    It 'defers archives with additional DLLs without extracting any files' {
      Set-Content (Join-Path $package 'dependency.dll') 'dependency'
      [IO.Compression.ZipFile]::CreateFromDirectory($package, $archive)
      $keepArchive = $false
      Add-Extension sample
      $dll | Should -Not -Exist
      $archive | Should -Not -Exist
      Should -Invoke Install-PhpExtension -Times 1 -Exactly -ParameterFilter { $Extension -eq 'sample' }
    }

    It 'uses the first compatible release without repeating package resolution' {
      [IO.Compression.ZipFile]::CreateFromDirectory($package, $archive)
      Mock Get-PeclArchiveUrl { if ($PackageVersion -eq '1.2.2') { 'package.zip' } }
      Add-Extension sample
      Get-Content $ini | Should -Contain "extension=$dll"
      Should -Invoke Get-PeclPackageVersion -Times 1 -Exactly
      Should -Invoke Get-PeclArchiveUrl -Times 2 -Exactly
      Should -Invoke Install-PhpExtension -Times 0
    }

    It 'stops after checking all releases when none match this build' {
      Mock Get-PeclArchiveUrl { '' }
      { Add-Extension sample } | Should -Throw '*Could not install*'
      Should -Invoke Get-PeclArchiveUrl -Times 2 -Exactly
      Should -Invoke Install-PhpExtension -Times 0
    }

    It 'keeps special sources, pins and unresolved package names on the regular installer' {
      Mock Get-PeclPackageVersion { throw 'Unknown package' }
      Add-Extension custom
      Install-RequestedExtension sample '1.2.3' stable $true
      Add-Extension sample
      Should -Invoke Get-PeclPackageVersion -Times 1 -Exactly
      Should -Invoke Install-PhpExtension -Times 3 -Exactly
    }

    It 'discards a corrupt archive instead of reusing it on subsequent runs' {
      Set-Content $archive 'invalid'
      { Add-Extension sample } | Should -Throw '*Could not install*'
      $archive | Should -Not -Exist
      $dll | Should -Not -Exist
    }

    It 'leaves no DLL or INI change if a new module cannot load' {
      [IO.Compression.ZipFile]::CreateFromDirectory($package, $archive)
      Mock Get-LoadedExtension {}
      $before = (Get-FileHash $ini).Hash
      { Add-Extension sample } | Should -Throw '*Could not install*'
      $dll | Should -Not -Exist
      (Get-FileHash $ini).Hash | Should -Be $before
    }
  }

  It 'leaves builtins alone and delegates missing extensions to PhpManager' {
    Add-Extension builtin
    Add-Extension absent
    Should -Invoke Get-PhpExtension -Times 0
    Should -Invoke Install-PhpExtension -Times 1 -Exactly -ParameterFilter { $Extension -eq 'absent' }
  }

  It 'probes a batch together and activates duplicate requests once' {
    Set-Content "$ext_dir/php_sample.dll" 'current'
    Set-Content "$ext_dir/php_engine.dll" 'current'
    Add-ExtensionBatch builtin,sample,engine,sample
    Should -Invoke Get-LoadedExtension -Times 2 -Exactly
    Should -Invoke Get-PhpExtension -Times 2 -Exactly
    Should -Invoke Install-PhpExtension -Times 0
    @(Select-String -Path $ini -Pattern 'extension=').Count | Should -Be 2
  }

  It 'checks builtins without enumerating DLLs or changing the INI' {
    $before = (Get-FileHash $ini).Hash
    Add-ExtensionBatch builtin,builtin
    Should -Invoke Get-LoadedExtension -Times 1 -Exactly -ParameterFilter { $Name.Count -eq 1 }
    Should -Invoke Get-PhpExtension -Times 0
    Should -Invoke Install-PhpExtension -Times 0
    (Get-FileHash $ini).Hash | Should -Be $before
  }

  It 'installs missing DLLs and still enables local modules in a mixed batch' {
    Set-Content "$ext_dir/php_sample.dll" 'current'
    Add-ExtensionBatch sample,absent,builtin
    Should -Invoke Install-PhpExtension -Times 1 -Exactly -ParameterFilter { $Extension -eq 'absent' }
    Get-Content $ini | Should -Contain "extension=$(Join-Path $ext_dir 'php_sample.dll')"
  }

  It 'restores the original INI byte for byte when a DLL fails to load' {
    Set-Content "$ext_dir/php_sample.dll" 'current'
    $before = (Get-FileHash $ini).Hash
    Mock Get-LoadedExtension {}
    { Enable-LocalExtension sample } | Should -Throw '*failed to load*'
    (Get-FileHash $ini).Hash | Should -Be $before
  }

  It 'uses a compatible cached version and preserves the installed DLL on a failed replacement' {
    Set-Content "$ext_dir/sample-1.2.3" 'current'
    Add-Extension sample stable '1.2.3'
    Should -Invoke Install-PhpExtension -Times 0
    Set-Content "$ext_dir/sample-2.0.0" 'stale'
    Mock Install-PhpExtension { throw 'unavailable' }
    { Add-Extension sample stable '2.0.0' } | Should -Throw '*Could not install*'
    Get-Content "$ext_dir/php_sample.dll" | Should -Be current
  }
}
