function Install-RequestedExtension
{
    <#
    .Synopsis
    Installs an extension when no compatible local DLL is available.

    .Parameter Extension
    The extension name.

    .Parameter Requested
    The requested version, if pinned.

    .Parameter Stability
    The requested release channel.

    .Parameter Explicit
    Whether the caller specified a version or stability.
    #>
    [OutputType()]
    param (
        $Extension,
        $Requested,
        $Stability,
        $Explicit
    )
    if ($context.Nightly -and $Extension -in (Get-Content "$src\configs\windows_extensions")) {
        Add-ExtensionFromGithub $Extension
        return
    }

    $deps = "$ext_dir\$Extension-vc$($installed.VCVersion)-$arch"
    $params = @{
        Extension = $Extension
        Path = $php_dir
        AdditionalFilesPath = $deps
        NoDependencies = $true
        MinimumStability = $Stability
        MaximumStability = 'stable'
    }
    if ($Stability -eq 'stable') {
        foreach ($rule in $context.Config.minimumStability) {
            if ($version -notmatch $rule.php) {
                continue
            }
            if ($rule.extension -and ($Extension -ne $rule.extension -or $Explicit)) {
                continue
            }
            $params.MinimumStability = $rule.stability
            break
        }
    }
    if ($Requested) {
        $params.Version = $Requested
        $params.MaximumStability = $Stability
    }
    if (-not $Explicit -and (Install-PeclRelease $Extension $params.MinimumStability)) {
        return
    }
    New-Item $deps -Type Directory -Force >$null
    Install-PhpExtension @params
    Set-ExtensionPrerequisites $Extension
}
