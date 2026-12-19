function Enable-LocalExtension
{
    <#
    .Synopsis
    Enables local extensions in the active PHP configuration.

    .Description
    Check only the requested modules and restore the original INI file if activation fails.

    .Parameter Extension
    The extension names to enable.

    .Parameter Info
    Previously inspected DLL metadata for a single extension.

    .Parameter IfAvailable
    Skip missing DLLs and report incompatible ones.
    #>
    [OutputType()]
    param (
        [Parameter(Mandatory = $true)]
        [string[]]$Extension,
        $Info,
        [switch]$IfAvailable
    )
    $names = if ($Info) {
        $Info.Name
    } else {
        $Extension
    }
    $loaded = @(Get-LoadedExtension $names)
    $pending = @(foreach ($name in $names) {
        if ($name -in $loaded) {
            continue
        }
        $module = if ($Info) {
            $Info
        } else {
            Get-LocalExtension $name -FailOnInvalid:$IfAvailable
        }
        if ($module) {
            $module
        } elseif (-not $IfAvailable) {
            throw "No compatible DLL for $name"
        }
    })
    if (-not $pending) {
        return
    }

    $path = $installed.IniPath
    $original = [IO.File]::ReadAllBytes($path)
    $directives = foreach ($module in $pending) {
        $key = if ($module.Type -eq 'Zend') {
            'zend_extension'
        } else {
            'extension'
        }
        "$key=$($module.Filename)"
    }
    try {
        Add-Content -LiteralPath $path -Value (@('') + $directives) -ErrorAction Stop
        $active = @(Get-LoadedExtension $pending.Name)
        foreach ($module in $pending) {
            if ($module.Name -notin $active) {
                throw "PHP failed to load $($module.Filename)"
            }
        }
    } catch {
        [IO.File]::WriteAllBytes($path, $original)
        throw
    }
}
