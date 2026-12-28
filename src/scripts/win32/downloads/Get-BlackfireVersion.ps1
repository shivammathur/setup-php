function Get-BlackfireVersion
{
    <#
    .Synopsis
    Resolves the Blackfire CLI or PHP probe version.

    .Parameter PhpVersion
    The PHP series without a dot (e.g. 83) for a probe. Omit for the CLI.
    #>
    [OutputType([string])]
    param (
        [ValidatePattern('^\d+$')]
        [string]$PhpVersion
    )
    try {
        $releases = (Get-File -Url 'https://blackfire.io/api/v1/releases' -TimeoutSec 10 -RetryDelaySec 5).Content | ConvertFrom-Json -ErrorAction Stop
        $release = if ($PhpVersion) { $releases.probe.php } else { $releases.cli }
        if ($release -is [string] -and $release -match '^\d+\.\d+\.\d+$') {
            return $release
        }
    } catch {
        Write-Verbose "Could not read Blackfire releases: $_"
    }

    # Blackfire also publishes the component versions in its Homebrew tap on GitHub.
    $formula = if ($PhpVersion) { "blackfire-php$PhpVersion" } else { 'blackfire' }
    $url = "https://raw.githubusercontent.com/blackfireio/homebrew-blackfire/master/Formula/$formula.rb"
    $content = (Get-File -Url $url -TimeoutSec 10 -RetryDelaySec 5).Content
    if ($content -match '(?m)^\s*version\s+[''"](\d+\.\d+\.\d+)[''"]\s*$') {
        return $Matches[1]
    }
    throw "Could not determine the $formula version"
}
