#Requires -Version 5.1
<#
.SYNOPSIS
    Removes known build artifacts from the DressForTheOccasion repository.

.DESCRIPTION
    Allowlist-driven cleanup: only ever removes what matches the artifact
    categories declared at the top of the script. This repository has no
    Python tooling and no scraper output, so the only artifact category is
    the dist\ packaging output. Anything else is left alone and reported
    as skipped.

.EXAMPLE
    .\cleanup.ps1

    Removes dist\ when it exists.

.EXAMPLE
    .\cleanup.ps1 -WhatIf

    Dry run: prints what would be removed and touches nothing.
#>
[System.Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSAvoidUsingWriteHost', '', Justification = 'Cleanup reports colour-coded status to the operator.')]
[CmdletBinding(SupportsShouldProcess)]
param()

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

# Allowlist-driven cleanup: only ever remove what matches these categories.
# Never pattern-scavenge -- cleanup scripts cause disasters when they find
# things you forgot existed.
# NOTE: keep these lists in sync with install.ps1, pack.ps1, and .gitignore.
$artifactDirs = @(
    'dist'
)
$excludedDirs = @('.git')

# $PSScriptRoot is the repository root: this script lives at the top of the
# addon folder itself.
$repoRoot = $PSScriptRoot

# --- Repo-root anchor and marker guard: refuse to run somewhere wrong.
if (-not (Test-Path -LiteralPath (Join-Path -Path $repoRoot -ChildPath '.git'))) {
    throw "No .git marker found in '$repoRoot' - refusing to clean a directory that does not look like the DressForTheOccasion repository."
}

function Remove-TreeSkippingDirs {
    # Recursive remove used for artifact directories: walks the tree,
    # prunes excluded directory names, and deletes everything else. Matches
    # on leaf names only, relative to the artifact being removed.
    param(
        [string]$Path,
        [string[]]$SkipDirNames,
        [ref]$FileCountRef,
        [ref]$BytesRef
    )

    foreach ($child in @(Get-ChildItem -LiteralPath $Path -Force)) {
        if ($child.PSIsContainer) {
            if ($SkipDirNames -contains $child.Name) { continue }
            Remove-TreeSkippingDirs -Path $child.FullName -SkipDirNames $SkipDirNames `
                -FileCountRef $FileCountRef -BytesRef $BytesRef
        } else {
            $FileCountRef.Value++
            $BytesRef.Value += $child.Length
            Remove-Item -LiteralPath $child.FullName -Force
        }
    }
    if (@(Get-ChildItem -LiteralPath $Path -Force).Count -eq 0) {
        Remove-Item -LiteralPath $Path -Force
    }
}

$removedFiles = 0
$removedBytes = 0
$removedTargets = 0
$targets = @()

# --- Collect artifact directories (leaf-name match at their known paths).
foreach ($dir in $artifactDirs) {
    $path = Join-Path -Path $repoRoot -ChildPath ($dir -replace '\\', [System.IO.Path]::DirectorySeparatorChar)
    if (Test-Path -LiteralPath $path -PathType Container) {
        $targets += ,@($path, $dir)
    }
}

if ($targets.Count -eq 0) {
    Write-Host "Nothing to clean." -ForegroundColor Green
    return
}

foreach ($target in $targets) {
    $targetPath = $target[0]
    $label = $target[1]
    $countRef = [ref]0
    $bytesRef = [ref]0

    # One ShouldProcess gate per target: -WhatIf prints one clear line per
    # artifact and nothing is removed on a dry run.
    if ($PSCmdlet.ShouldProcess($targetPath, "remove artifact '$label'")) {
        Remove-TreeSkippingDirs -Path $targetPath -SkipDirNames $excludedDirs `
            -FileCountRef $countRef -BytesRef $bytesRef
        $removedFiles += $countRef.Value
        $removedBytes += $bytesRef.Value
        $removedTargets++
        Write-Host "Removed '$label' ($($countRef.Value) files, $([Math]::Round($bytesRef.Value / 1KB, 1)) KB)." -ForegroundColor Green
    }
}

# Success reporting only after at least one gate passed; a dry run's only
# output is the ShouldProcess lines themselves.
if ($removedTargets -gt 0) {
    Write-Host "Cleaned $removedTargets artifact(s): $removedFiles file(s), $([Math]::Round($removedBytes / 1KB, 1)) KB freed." -ForegroundColor Green
}
