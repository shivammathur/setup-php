function Get-PathFromRegistry
{
    <#
    .Synopsis
    Reads the user and machine PATH values from the registry.

    .Outputs
    The combined search path, with user directories first.
    #>
    [OutputType([string])]
    param (
    )
    return [System.Environment]::GetEnvironmentVariable("Path", "User") + ";" +
        [System.Environment]::GetEnvironmentVariable("Path", "Machine")
}
