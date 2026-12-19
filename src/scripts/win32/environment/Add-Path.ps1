function Add-Path
{
    <#
    .Synopsis
    Adds a directory to PATH.

    .Parameter PathItem
    The directory to add.

    .Parameter Force
    Add the directory even if it is already on PATH.
    #>
    [OutputType()]
    param (
        [string]$PathItem,
        [switch]$Force
    )
    if (-not($Force) -and "$env:PATH;".contains("$PathItem;")) {
        return
    }
    if ($env:GITHUB_PATH) {
        Add-Content $PathItem -Path $env:GITHUB_PATH -Encoding utf8
        $env:PATH = $env:PATH.TrimEnd(';') + ";$PathItem;"
    } else {
        $newPath = (Get-ItemProperty -Path 'hkcu:\Environment' -Name PATH).Path.replace("$PathItem;", '')
        $newPath = $PathItem + ';' + $newPath
        Set-ItemProperty -Path 'hkcu:\Environment' -Name Path -Value $newPath
        $env:Path = Get-PathFromRegistry
        $definition = "function Get-PathFromRegistry {${function:Get-PathFromRegistry}}"
        Add-ToProfile $current_profile 'Get-PathFromRegistry' ($definition + [Environment]::NewLine + '$env:Path = Get-PathFromRegistry')
    }
}
