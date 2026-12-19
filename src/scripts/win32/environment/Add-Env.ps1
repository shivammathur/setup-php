function Add-Env
{
    <#
    .Synopsis
    Sets an environment variable for subsequent workflow steps or the current user.

    .Parameter EnvName
    The variable name.

    .Parameter EnvValue
    The value to assign.
    #>
    [OutputType()]
    param (
        [string]$EnvName,
        [string]$EnvValue
    )
    if ($env:GITHUB_ENV) {
        Add-Content "$EnvName=$EnvValue" -Path $env:GITHUB_ENV -Encoding utf8
    } else {
        Set-ItemProperty -Path 'hkcu:\Environment' -Name $EnvName -Value $EnvValue
        Add-ToProfile $current_profile $EnvName "`$env:$EnvName=`"$EnvValue`""
    }
}
