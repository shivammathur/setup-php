function Get-PhpReleaseAsset
{
    <#
    .Synopsis
    Looks up an archive in the PHP release manifest.

    .Parameter Context
    The Windows PHP setup context returned by New-PhpContext.

    .Parameter Type
    The kind of archive to select.

    .Parameter Stability
    The release channel in the manifest.

    .Outputs
    The archive filename for the requested build.
    #>
    [OutputType([string])]
    param (
        $Context,
        [ValidateSet('php', 'debug')]
        [string]$Type,
        [ValidateSet('stable', 'dev')]
        [string]$Stability = 'stable'
    )
    $thread_safety = if ($Context.ThreadSafe) {
        'ts'
    } else {
        'nts'
    }
    $asset = $Context.Manifest.$Stability.$Type.$thread_safety.($Context.Architecture)
    if ($null -eq $asset) {
        throw "Asset not found in the php$($Context.Version) release manifest"
    }
    return $asset
}
