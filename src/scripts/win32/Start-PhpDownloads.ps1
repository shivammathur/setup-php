function Start-PhpDownloads
{
    <#
    .Synopsis
    Starts independent downloads while the runner is being configured.

    .Parameter Context
    The Windows PHP setup context returned by New-PhpContext.

    .Parameter ToolUrls
    The resolved tool URLs to prefetch.
    #>
    [OutputType()]
    param (
        $Context,
        [string[]]$ToolUrls
    )
    if ($Context.Architecture -ne $Context.Config.architectures.'64' -or $Context.ThreadSafe -or $Context.Debug -or
        $Context.Version -eq 'pre' -or $Context.Nightly -or
        [version]$Context.Version -lt [version]$Context.Config.minimumDirectInstall) {
        return
    }

    $client = [Net.Http.HttpClient]::new()
    $Context.Downloads = @{
        Client = $client
        Architecture = $Context.Architecture
        Tools = [hashtable]::new([StringComparer]::Ordinal)
    }
    $requests = $Context.Downloads
    $client.DefaultRequestHeaders.UserAgent.ParseAdd($tool_user_agent)
    $client.Timeout = [TimeSpan]::FromSeconds($Context.Config.prefetchTimeoutSeconds)
    if (-not (Test-Path -LiteralPath "$($Context.BinDir)\PhpManager\PhpManager.psm1" -PathType Leaf)) {
        $requests.PhpManager = $client.GetByteArrayAsync($Context.Config.phpManager)
    }
    foreach ($url in $ToolUrls) {
        if (-not $requests.Tools.ContainsKey($url)) {
            $requests.Tools[$url] = $client.GetByteArrayAsync($url)
        }
    }

    # File metadata is only a prefetch hint. Probe the executable before choosing a build.
    $current = (Get-Item "$($Context.PhpDir)\php.exe" -ErrorAction SilentlyContinue).VersionInfo
    if ("$($current.FileMajorPart).$($current.FileMinorPart)" -eq $Context.Version) {
        if (-not $Context.Update) {
            return
        }
        $requests.CurrentVersion = "$($Context.Version).$($current.FileBuildPart)"
        $requests.Releases = $client.GetStringAsync("$($Context.Config.phpWindows)/releases/releases.json")
    }
    $requests.Manifest = $client.GetStringAsync("$($Context.Builder)/releases/download/php$($Context.Version)/manifest.json")
}
