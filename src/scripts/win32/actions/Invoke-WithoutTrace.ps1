function Invoke-WithoutTrace
{
    <#
    .Synopsis
    Runs a script block with PowerShell tracing temporarily disabled.

    .Parameter Script
    The code to run. Expand sensitive values inside this block.

    .Outputs
    Any output from the script block.
    #>
    [OutputType([object])]
    param (
        [scriptblock]$Script
    )
    Set-PSDebug -Off
    $previous_trace = $setup_php_trace
    $setup_php_trace = 0
    try {
        & $Script
    } finally {
        Set-PSDebug -Trace $previous_trace
    }
}
