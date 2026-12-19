function Add-ToProfile
{
    <#
    .Synopsis
    Appends a line to a PowerShell profile if the search pattern is absent.

    .Parameter input_profile
    The profile to update.

    .Parameter search
    The pattern to look for in the profile.

    .Parameter value
    The line to append.
    #>
    [OutputType()]
    param (
        [Parameter(Mandatory = $true, Position = 0)]
        [ValidateNotNull()]
        [ValidateLength(1, [int]::MaxValue)]
        [string]$input_profile,
        [Parameter(Mandatory = $true, Position = 1)]
        [ValidateNotNull()]
        [ValidateLength(1, [int]::MaxValue)]
        [string]$search,
        [Parameter(Mandatory = $true, Position = 2)]
        [ValidateNotNull()]
        [ValidateLength(1, [int]::MaxValue)]
        [string]$value
    )
    if (-not (Select-String -LiteralPath $input_profile -Pattern $search -CaseSensitive -Quiet)) {
        Add-Content -Path $input_profile -Value $value
    }
}
