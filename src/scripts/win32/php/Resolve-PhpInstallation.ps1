function Resolve-PhpInstallation
{
    <#
    .Synopsis
    Resolves the requested PHP version and architecture and selects a setup operation.

    .Parameter Context
    The Windows PHP setup context returned by New-PhpContext.

    .Parameter Installed
    The detected installation, if any.

    .Outputs
    The operation to perform on the runner.
    #>
    [OutputType([string])]
    param (
        $Context,
        $Installed
    )
    if ($Context.Version -eq 'pre') {
        if (-not $Installed) {
            throw 'No pre-installed PHP version found'
        }
        $Context.Version = $Installed.MajorMinorVersion
        $Context.Architecture = $Installed.Architecture
        $Context.Nightly = [version]$Context.Version -ge $Context.NightlyVersion
    }
    if (-not $Installed -or $Installed.MajorMinorVersion -ne $Context.Version -or
        $Installed.ThreadSafe -ne $Context.ThreadSafe) {
        if ($Context.Nightly) {
            return 'Nightly'
        }
        return 'Install'
    }
    # The OS architecture is a default for a new installation only.
    $Context.Architecture = $Installed.Architecture
    if ($Context.Update -or $Context.Debug -or $Context.ThreadSafe) {
        return 'Update'
    }
    return 'Reuse'
}
