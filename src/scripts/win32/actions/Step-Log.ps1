function Step-Log
{
    <#
    .Synopsis
    Formats a heading for a setup step.

    .Parameter message
    The step title.

    .Outputs
    The formatted heading.
    #>
    [OutputType([string])]
    param (
        $message
    )
    "`n`e[90;1m==> `e[0m`e[37;1m$message `e[0m"
}
