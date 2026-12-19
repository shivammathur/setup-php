function Get-LocalExtension
{
    <#
    .Synopsis
    Finds a compatible DLL for a requested extension.

    .Description
    Check the standard filenames before trying versioned and other matching filenames.

    .Parameter Extension
    The extension name or handle.

    .Parameter FailOnInvalid
    Report an error if matching DLLs exist but none are compatible.

    .Outputs
    PhpManager metadata for the first compatible DLL.
    #>
    [OutputType([psobject])]
    param (
        [Parameter(Mandatory = $true)]
        [ValidatePattern('^[a-z0-9_][a-z0-9_-]*$')]
        [string]$Extension,
        [switch]$FailOnInvalid
    )
    $candidate = $null
    foreach ($stem in "php_$Extension", $Extension) {
        $file = Join-Path $ext_dir "$stem.dll"
        if ([IO.File]::Exists($file)) {
            $candidate = $file
            $info = Get-ExtensionInfo $file $Extension
            if ($info) {
                return $info
            }
        }
    }
    $versioned = @()
    $alternatives = @()
    foreach ($stem in "php_$Extension", $Extension) {
        foreach ($file in [IO.Directory]::EnumerateFiles($ext_dir, "$stem*.dll")) {
            $base = [IO.Path]::GetFileNameWithoutExtension($file)
            if ($base -match "^${stem}[-_.]?\d") {
                $versioned += $file
            } elseif ($base -match "^${stem}[-_.]") {
                $alternatives += $file
            }
        }
    }
    foreach ($file in $versioned + $alternatives) {
        $candidate = $file
        $info = Get-ExtensionInfo $file $Extension
        if ($info) {
            return $info
        }
    }
    if ($candidate -and $FailOnInvalid) {
        throw "No compatible DLL for $Extension (found $candidate)"
    }
}
