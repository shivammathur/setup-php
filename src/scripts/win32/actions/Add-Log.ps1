function Add-Log
{
    <#
    .Synopsis
    Writes a setup result and stops on failures when fail-fast is enabled.

    .Parameter mark
    The status symbol for the result.

    .Parameter subject
    The component being set up.

    .Parameter message
    The result to display.

    .Outputs
    The formatted status line.
    #>
    [OutputType([string])]
    param (
        $mark,
        $subject,
        $message
    )
    $color = if ($mark -eq $tick) {
        32
    } else {
        31
    }
    "`e[${color};1m$mark `e[0m`e[34;1m$subject `e[0m`e[90;1m$message `e[0m"
    if ($mark -ne $tick -and $env:fail_fast -eq 'true') {
        Write-Error $message -ErrorAction Stop
    }
}
