#requires -Version 5.1
<#
.SYNOPSIS
    Replaces linux/ with one commit of ubuntu-dev-bootstrap. For developers of this repository.
.DESCRIPTION
    The only way to change linux/. It takes the files from the commit itself, never from a working folder, and only
    those that are needed at run time. linux/SOURCE.json then names the commit and the SHA-256 of every file. The
    engine refuses to run anything that differs from it. Review the change with git diff before you commit it.
.PARAMETER Source
    A folder with a clone, or an https address.
.PARAMETER Commit
    The full 40-character id. A branch or a tag can move, so neither is accepted.
.PARAMETER Destination
    Where to write. Default: linux/ in this repository.
.EXAMPLE
    ./tools/Update-LinuxInstaller.ps1 -Source ../ubuntu-dev-bootstrap -Commit 0123456789abcdef0123456789abcdef01234567
#>
param(
    [Parameter(Mandatory = $true)][string]$Source,
    [Parameter(Mandatory = $true)][string]$Commit,
    [string]$Destination = (Join-Path (Split-Path -Parent $PSScriptRoot) 'linux')
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
. (Join-Path (Split-Path -Parent $PSScriptRoot) 'lib/Common.ps1')
$repository = 'https://github.com/profemzy/ubuntu-dev-bootstrap'
# Everything apply.sh reads, and the licence. Its tests, documents and older scripts stay out.
$wanted = @('apply.sh', 'lib', 'LICENSE')

function Invoke-Git {
    param([Parameter(Mandatory = $true)][string[]]$ArgumentList)
    return (Invoke-Native -FilePath 'git' -ArgumentList $ArgumentList -Quiet -AllowedExitCodes 0).Output
}

if ($Commit -cnotmatch '\A[0-9a-f]{40}\z') { throw 'Give the full 40-character commit id.' }
$work = Join-Path ([System.IO.Path]::GetTempPath()) ('windev-linux-' + [guid]::NewGuid().ToString('N'))
[void](New-Item -ItemType Directory -Path $work)
try {
    if (Test-Path -LiteralPath $Source -PathType Container) {
        $clone = (Resolve-Path -LiteralPath $Source).ProviderPath
        if (Invoke-Git @('-C', $clone, 'rev-parse', '--show-prefix')) { throw "'$Source' is not the top folder of a Git repository." }
        # What was tested may be the working folder, so it must be the same as the commit.
        if (Invoke-Git @('-C', $clone, 'status', '--porcelain', '--untracked-files=all', '--', 'apply.sh', 'lib')) { throw "'$Source' has changes in apply.sh or lib that are not committed." }
    } elseif ($Source -cmatch '\Ahttps://[A-Za-z0-9][A-Za-z0-9._~/-]*\z') {
        $clone = Join-Path $work 'clone'
        [void](Invoke-Git @('clone', '--quiet', '--no-checkout', '--', $Source, $clone))
    } else {
        throw "'$Source' is neither a folder nor an https address."
    }
    if ((Invoke-Native -FilePath 'git' -ArgumentList @('-C', $clone, 'cat-file', '-e', "$Commit^{commit}") -Quiet).ExitCode -ne 0) { throw "Commit $Commit is not in '$Source'." }

    $names = foreach ($line in @((Invoke-Git (@('-C', $clone, '-c', 'core.quotePath=true', 'ls-tree', '-r', $Commit, '--') + $wanted)) -split '\r?\n')) {
        if ($line -cnotmatch '\A(100644|100755) blob [0-9a-f]+\t([A-Za-z0-9_-][A-Za-z0-9._/-]*)\z') { throw "Only ordinary files with plain names can be copied, not: $line" }
        $Matches[2]
    }
    $names = [string[]]@($names)
    [Array]::Sort($names, [System.StringComparer]::Ordinal)
    foreach ($needed in 'apply.sh', 'lib/items.conf') { if ($names -cnotcontains $needed) { throw "Commit $Commit has no $needed." } }

    # The archive holds the bytes of the commit. A checkout could change line endings.
    $archive = Join-Path $work 'files.zip'
    [void](Invoke-Git (@('-C', $clone, '-c', 'core.autocrlf=false', '-c', 'core.eol=lf', 'archive', '--format=zip', "--output=$archive", $Commit, '--') + $wanted))
    $files = Join-Path $work 'files'
    Add-Type -AssemblyName System.IO.Compression.FileSystem
    [System.IO.Compression.ZipFile]::ExtractToDirectory($archive, $files)

    $hashes = [ordered]@{}
    foreach ($name in $names) {
        $bytes = [System.IO.File]::ReadAllBytes((Join-Path $files $name))
        if ($name -cmatch '\.(sh|conf)\z' -and [Array]::IndexOf($bytes, [byte]13) -ge 0) { throw "$name has Windows line endings." }
        $hashes[$name] = Get-FileSha256 -Bytes $bytes
    }
    if (Test-Path -LiteralPath $Destination) {
        if (-not (Test-Path -LiteralPath (Join-Path $Destination 'SOURCE.json')) -and @(Get-ChildItem -LiteralPath $Destination -Force).Count -gt 0) {
            throw "'$Destination' has files but no SOURCE.json, so it was not made by this script. Nothing was changed."
        }
        Remove-Item -LiteralPath $Destination -Recurse -Force
    }
    foreach ($name in $names) {
        $target = Join-Path $Destination $name
        [void](New-Item -ItemType Directory -Path (Split-Path -Parent $target) -Force)
        Copy-Item -LiteralPath (Join-Path $files $name) -Destination $target
    }
    $record = [ordered]@{ schemaVersion = 1; repository = $repository; commit = $Commit; files = $hashes }
    [System.IO.File]::WriteAllText((ConvertTo-FullPath -Path (Join-Path $Destination 'SOURCE.json')), ((ConvertTo-Json -InputObject $record) -replace '\r', '') + "`n")
    [void](Get-LinuxInstaller -Path $Destination)
    Write-Host "Copied $($names.Count) files of commit $Commit to $Destination"
} finally {
    Remove-Item -LiteralPath $work -Recurse -Force -ErrorAction SilentlyContinue
}
