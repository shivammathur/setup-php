function Merge-PhpUpdate
{
    <#
    .Synopsis
    Applies a staged PHP patch and restores replaced files if the update fails.

    .Parameter Stage
    The directory containing the validated build.

    .Parameter Destination
    The existing PHP installation on the same volume.
    #>
    [OutputType()]
    param (
        [string]$Stage,
        [string]$Destination
    )
    $backup = Join-Path $Destination ([IO.Path]::GetRandomFileName())
    [void][IO.Directory]::CreateDirectory($backup)
    $changes = @{}
    try {
        foreach ($file in [IO.Directory]::EnumerateFiles($Stage, '*', 'AllDirectories')) {
            $target = $Destination + $file.Substring($Stage.Length)
            $previous = $null
            if ([IO.File]::Exists($target)) {
                $previous = [IO.Path]::Combine($backup, [string]$changes.Count)
                [IO.File]::Replace($file, $target, $previous)
            } else {
                [IO.File]::Move($file, $target)
            }
            $changes[$target] = $previous
        }
    } catch {
        $failed = @()
        foreach ($target in $changes.Keys) {
            try {
                if ($changes[$target]) {
                    [IO.File]::Move($changes[$target], $target, $true)
                } else {
                    [IO.File]::Delete($target)
                }
            } catch {
                $failed += $target
            }
        }
        if ($failed) {
            throw "PHP update failed: $_. Could not restore $failed. Backups retained in $backup"
        }
        [IO.Directory]::Delete($backup, $true)
        throw
    }
    [IO.Directory]::Delete($backup, $true)
}
