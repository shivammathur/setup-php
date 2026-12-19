function Install-PSPackage
{
    <#
    .Synopsis
    Installs a PowerShell module for this and subsequent steps.

    .Description
    Import the local module and register it in the setup profile. Fall back to the PowerShell Gallery if needed.

    .Parameter package
    The module name.

    .Parameter psm1_path
    The relative module path without the .psm1 extension.

    .Parameter url
    The module archive URL.

    .Parameter cmdlet
    The command used to verify the import.

    .Parameter Download
    A pending download of the module archive.
    #>
    [OutputType()]
    param (
        [Parameter(Mandatory = $true, Position = 0)]
        $package,
        [Parameter(Mandatory = $true, Position = 1)]
        $psm1_path,
        [Parameter(Mandatory = $true, Position = 2)]
        $url,
        [Parameter(Mandatory = $true, Position = 3)]
        $cmdlet,
        $Download
    )
    $module_path = "$bin_dir\$psm1_path.psm1"
    $imported = $false
    try {
        if (-not (Test-Path $module_path -PathType Leaf)) {
            $zip_file = "$bin_dir\$package.zip"
            Get-File -Url $url -OutFile $zip_file -Download $Download
            if ($Download) {
                [IO.Compression.ZipFile]::ExtractToDirectory($zip_file, $bin_dir, $true)
            } else {
                Expand-Archive -Path $zip_file -DestinationPath $bin_dir -Force -ErrorAction Stop
            }
        }
        Import-Module $module_path -ErrorAction Stop
        $imported = $null -ne (Get-Command $cmdlet -ErrorAction SilentlyContinue)
    } catch {
        Write-Verbose "Could not load $package from $module_path. Trying the PowerShell Gallery: $_"
    }
    if ($imported) {
        Add-ToProfile $current_profile ([regex]::Escape($module_path)) "Import-Module '$module_path'"
    } else {
        Install-Module -Name $package -Force
    }
}
