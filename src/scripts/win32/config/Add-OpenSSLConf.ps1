function Add-OpenSSLConf
{
    <#
    .Synopsis
    Sets the OpenSSL configuration path for the current user and subsequent workflow steps.
    #>
    [OutputType()]
    param (
    )
    try {
        if ([IO.File]::Exists($env:OPENSSL_CONF)) {
            Set-OpenSSLConf -Path $env:OPENSSL_CONF -Target User
        } else {
            Set-OpenSSLConf -Target User
        }
    } catch {
        New-Item $php_dir\extras\openssl.cnf -Type File -Force > $null 2>&1
        Set-OpenSSLConf -Path $php_dir\extras\openssl.cnf -Target User
    }
    Add-Env -EnvName OPENSSL_CONF -EnvValue $env:OPENSSL_CONF
}
