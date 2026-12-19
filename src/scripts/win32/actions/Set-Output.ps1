function Set-Output
{
    <#
    .Synopsis
    Sets a GitHub Actions step output.

    .Parameter output
    The output name.

    .Parameter value
    The value to publish.
    #>
    [OutputType()]
    param (
        [Parameter(Mandatory = $true, Position = 0)]
        [ValidateNotNull()]
        [ValidateLength(1, [int]::MaxValue)]
        [string]$output,
        [Parameter(Mandatory = $true, Position = 1)]
        [ValidateNotNull()]
        [ValidateLength(1, [int]::MaxValue)]
        [string]$value
    )
    if ($env:GITHUB_ACTIONS -eq 'true') {
        Add-Content "$output=$value" -Path $env:GITHUB_OUTPUT -Encoding utf8
    }
}
