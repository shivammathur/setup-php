function Get-BlackfireBinary
{
    <#
    .Synopsis
    Downloads the Blackfire CLI archive or PHP probe to a temporary file before replacing the target.
    #>
    [OutputType()]
    param (
        [string]$Url,
        [string]$OutFile
    )
    # A partial DLL must not be mistaken for an installed probe on the next run.
    $temp = "$OutFile.$([IO.Path]::GetRandomFileName())"
    try {
        Get-File -Url $Url -OutFile $temp -TimeoutSec 60 -RetryDelaySec 5
        [IO.File]::Move($temp, $OutFile, $true)
    } finally {
        [IO.File]::Delete($temp)
    }
}
