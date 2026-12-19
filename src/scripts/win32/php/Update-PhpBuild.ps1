function Update-PhpBuild
{
    <#
    .Synopsis
    Updates an installed PHP build to the latest available patch.

    .Description
    Use the mirror only when it matches the official release index. Let PhpManager resolve other builds.

    .Parameter Context
    The Windows PHP setup context returned by New-PhpContext.

    .Parameter Installed
    The current PHP build information.

    .Outputs
    When PhpManager handles the update, it returns whether it installed a newer release.
    #>
    [OutputType([bool])]
    param (
        $Context,
        $Installed
    )
    $downloads = $Context.Downloads
    if ($downloads.Releases -and $downloads.Architecture -eq $Context.Architecture -and
        $Installed.FullVersion -match '^\d+\.\d+\.\d+$') {
        $Context.UpdateStarted = $false
        try {
            $releases = $downloads.Releases.GetAwaiter().GetResult() | ConvertFrom-Json -ErrorAction Stop
            $latest = $releases.($Context.Version).version
            if ($latest -notmatch '^\d+\.\d+\.\d+$' -or -not $latest.StartsWith("$($Context.Version).")) {
                throw 'Missing or invalid PHP release version'
            }
            if ([version]$Installed.FullVersion -ge [version]$latest) {
                return
            }
            if ($Context.Manifest.stable.version -ne $latest) {
                throw 'PHP mirror is out of date'
            }
            Install-PhpFromCache $Context -Update
            return
        } catch {
            # A version check cannot determine whether every file was replaced.
            if ($Context.UpdateStarted) {
                throw
            }
            Write-Verbose "Falling back to Update-Php: $_"
        }
    }
    Update-Php -Path $Context.PhpDir
}
