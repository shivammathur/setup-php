function Test-ExtensionVersion
{
    <#
    .Synopsis
    Checks an extension version against a numeric pin and release channel.

    .Parameter Actual
    The version reported by PHP or the DLL.

    .Parameter Requested
    The requested numeric version or version prefix.

    .Parameter Stability
    The requested release channel.

    .Outputs
    True if both the version and release channel match.
    #>
    [OutputType([bool])]
    param (
        [string]$Actual,
        [string]$Requested,
        [string]$Stability
    )
    $prefix = [regex]::Escape($Requested)
    if ($Actual -notmatch "^${prefix}(?:\.\d+)*(?:[-_.]?([a-z]+)\d*)?$") {
        return $false
    }
    $channel = $Matches[1]
    if (-not $channel) {
        return $Stability -eq 'stable'
    }
    if ($channel -in 'dev', 'preview') {
        $channel = 'devel'
    }
    return $channel -eq $Stability
}
