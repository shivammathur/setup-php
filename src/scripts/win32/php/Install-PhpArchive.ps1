function Install-PhpArchive
{
    <#
    .Synopsis
    Extracts and validates a PHP build before replacing files in the installation directory.

    .Parameter Context
    The Windows PHP setup context returned by New-PhpContext.

    .Parameter Archive
    The local PHP archive.

    .Parameter Release
    The exact PHP release expected in the archive.

    .Parameter Update
    Back up replaced files so a failed patch update can be rolled back.
    #>
    [OutputType()]
    param (
        $Context,
        [string]$Archive,
        [string]$Release,
        [switch]$Update
    )
    $php_dir = $Context.PhpDir
    $stage = Join-Path $php_dir ([IO.Path]::GetRandomFileName())
    try {
        [IO.Compression.ZipFile]::ExtractToDirectory($Archive, $stage)
        $actual = Get-PhpBuildInfo $Context -Path $stage
        if (-not $actual -or $actual.FullVersion -ne $Release -or $actual.Architecture -ne $Context.Architecture -or
            $actual.ThreadSafe -ne $Context.ThreadSafe) {
            throw "Could not run PHP $Release with the requested architecture and thread safety"
        }
        foreach ($directory in [IO.Directory]::EnumerateDirectories($stage, '*', 'AllDirectories')) {
            [void][IO.Directory]::CreateDirectory($php_dir + $directory.Substring($stage.Length))
        }
        if ($Update) {
            $Context.UpdateStarted = $true
            Merge-PhpUpdate $stage $php_dir
            return
        }
        foreach ($file in [IO.Directory]::EnumerateFiles($stage, '*', 'AllDirectories')) {
            [IO.File]::Move($file, $php_dir + $file.Substring($stage.Length), $true)
        }
    } finally {
        if ([IO.Directory]::Exists($stage)) {
            [IO.Directory]::Delete($stage, $true)
        }
    }
}
