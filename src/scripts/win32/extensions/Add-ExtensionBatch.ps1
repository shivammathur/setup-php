function Add-ExtensionBatch
{
    <#
    .Synopsis
    Enables a group of extensions in one INI update.

    .Description
    Retry requests individually and in order if the group needs dependency handling or installation.

    .Parameter Extension
    The extension names in request order.

    .Outputs
    A setup result for each requested extension.
    #>
    [OutputType([string])]
    param (
        [string[]]$Extension
    )
    try {
        foreach ($name in $Extension) {
            if ([IO.File]::Exists("$env:TEMP\extdisabled\$name") -or
                [IO.Directory]::Exists("$ext_dir\$name-vc$($installed.VCVersion)-$arch")) {
                throw "Individual setup required for $name"
            }
        }
        Enable-LocalExtension -Extension ($Extension | Select-Object -Unique)
    } catch {
        Write-Verbose "Setting up extensions individually: $_"
        foreach ($name in $Extension) {
            Add-Extension $name
        }
        return
    }
    foreach ($name in $Extension) {
        Add-Log $tick $name 'Enabled'
    }
}
