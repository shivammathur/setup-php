function Install-ExtensionArchive
{
    <#
    .Synopsis
    Installs and enables a single extension DLL from a ZIP archive.

    .Parameter Extension
    The requested extension name.

    .Parameter Archive
    The downloaded extension archive.

    .Outputs
    False if the archive requires package-specific installation.
    #>
    [OutputType([bool])]
    param (
        [ValidatePattern('^[a-z0-9_][a-z0-9_-]*$')]
        [string]$Extension,
        [string]$Archive
    )
    $name = "php_$Extension.dll"
    $dll = Join-Path $ext_dir $name
    $stage = Join-Path $ext_dir ([IO.Path]::GetRandomFileName())
    $zip = [IO.Compression.ZipFile]::OpenRead($Archive)
    try {
        $files = @($zip.Entries.Where({ $_.Name -like '*.dll' }))
        if ($files.Count -ne 1 -or $files[0].Name -ne $name) {
            return $false
        }
        [IO.Compression.ZipFileExtensions]::ExtractToFile($files[0], $stage)
        [IO.File]::Move($stage, $dll)
    } finally {
        $zip.Dispose()
        [IO.File]::Delete($stage)
    }
    try {
        $info = Get-ExtensionInfo $dll $Extension
        if (-not $info) {
            throw "Incompatible DLL for $Extension"
        }
        Enable-LocalExtension -Extension $Extension -Info $info
        return $true
    } catch {
        [IO.File]::Delete($dll)
        throw
    }
}
