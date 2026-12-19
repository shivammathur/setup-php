function Initialize-Runner
{
    <#
    .Synopsis
    Prepares the runner directories, environment and PowerShell profile.

    .Parameter Context
    The Windows PHP setup context returned by New-PhpContext.
    #>
    [OutputType()]
    param (
        $Context
    )
    $env:PHPTS = if ($Context.ThreadSafe) {
        ''
    } else {
        '-nts'
    }
    $env:GROUP = if ($env:GITHUB_ACTIONS -eq 'true') {
        '::group::'
    } else {
        ''
    }
    $env:END_GROUP = if ($env:GITHUB_ACTIONS -eq 'true') {
        '::endgroup::'
    } else {
        ''
    }

    if (-not $Context.SelfHosted) {
        if (-not (Test-Path -LiteralPath $Context.Profile)) {
            New-Item $Context.Profile -ItemType File -Force >$null
        }
        Add-Path -PathItem $Context.BinDir -Force
        return
    }

    if ($env:RUNNER -eq 'github') {
        throw 'Runner set as github in self-hosted environment'
    }
    if ($Context.Version -ne 'pre' -and [version]$Context.Version -lt [version]$Context.Config.minimumSelfHosted) {
        throw "PHP $($Context.Version) is not supported on self-hosted runner"
    }
    Initialize-PSProfile -Path $Context.Profile >$null 2>&1
    foreach ($dir in $Context.BinDir, $Context.PhpDir) {
        New-Item $dir -ItemType Directory -Force >$null
        Add-Path -PathItem $dir
    }
    setx PHPROOT $Context.PhpDir >$null
    Add-Env -EnvName RUNNER_TOOL_CACHE -EnvValue $env:TEMP
}
