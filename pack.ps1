#Requires -Version 5.1
<#
.SYNOPSIS
    Packs the DressForTheOccasion addon into a versioned zip under dist\.

.DESCRIPTION
    Stages the install payload plus install.ps1 itself into a wrapper
    folder named after the addon (so the zip root mirrors the installed
    layout) and compresses it to dist\DressForTheOccasion-<version>.zip.
    The version comes from the addon manifest's ## Version: line unless
    -Version is given. Recipients have two install paths: extract the zip
    straight into the client's Interface\AddOns\ folder, or extract
    anywhere and run the bundled install.ps1.

.EXAMPLE
    .\pack.ps1

    Packs using the version from DressForTheOccasion.toc.

.EXAMPLE
    .\pack.ps1 -Version 1.0.0

    Packs with an explicit version stamp.

.EXAMPLE
    .\pack.ps1 -WhatIf

    Dry run: prints what would happen and touches nothing.
#>
[System.Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSAvoidUsingWriteHost', '', Justification = 'Packager reports colour-coded status to the operator.')]
[CmdletBinding(SupportsShouldProcess)]
param(
    # Version stamped into the archive name. Defaults to ## Version: from
    # DressForTheOccasion.toc.
    [Parameter()]
    [ValidatePattern('^\d+\.\d+(\.\d+)?$')]
    [string]$Version,

    # Where the zip lands. Defaults to dist\ under the repository root.
    [Parameter()]
    [string]$OutputPath
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

# Payload: everything the installed addon needs, plus install.ps1 itself so
# the archive supports the run-the-bundled-installer recipient path.
# NOTE: keep this list in sync with install.ps1 and cleanup.ps1.
$payloadItems = @(
    'DressForTheOccasion.lua',
    'DressForTheOccasion_Options.lua',
    'DressForTheOccasion.toc',
    'LICENSE',
    'README.md',
    'doc\img\screenshot-config.jpg',
    'doc\img\screenshot-banner.png'
)
$addonName = 'DressForTheOccasion'

# $PSScriptRoot is the repository root: this script lives at the top of the
# addon folder itself.
$repoRoot = $PSScriptRoot

# --- Payload validation: pack needs the payload plus the installer.
$requiredItems = @($payloadItems + 'install.ps1')
$missing = @(foreach ($item in $requiredItems) {
    if (-not (Test-Path -LiteralPath (Join-Path -Path $repoRoot -ChildPath $item))) { $item }
})
if ($missing.Count -gt 0) {
    throw "Missing required item(s) in '$repoRoot': $($missing -join ', ')"
}

# --- Version resolution from the addon manifest.
if (-not $Version) {
    $tocPath = Join-Path -Path $repoRoot -ChildPath 'DressForTheOccasion.toc'
    $versionLine = Get-Content -LiteralPath $tocPath |
        Where-Object { $_ -match '^##\s+Version:\s*(.+)$' } |
        Select-Object -First 1
    if (-not $versionLine) {
        throw "No '## Version:' line found in '$tocPath'. Pass -Version explicitly."
    }
    $Version = $versionLine -replace '^##\s+Version:\s*', '' -replace '\s+$', ''
}

# --- Output location.
if (-not $OutputPath) {
    $OutputPath = Join-Path -Path $repoRoot -ChildPath 'dist'
}
$archivePath = $null

# --- Staging: temp tree with a random suffix, removed in finally.
$stagingRoot = Join-Path -Path ([System.IO.Path]::GetTempPath()) `
    -ChildPath ("$addonName-pack-" + [System.IO.Path]::GetRandomFileName())
$stagedFiles = @()

try {
    # Wrapper folder = installed layout: the zip root contains <Name>\ so
    # recipients can extract straight into AddOns, or extract anywhere and
    # run the bundled install.ps1.
    $wrapper = Join-Path -Path $stagingRoot -ChildPath $addonName
    New-Item -Path $wrapper -ItemType Directory -Force | Out-Null

    foreach ($item in $requiredItems) {
        # Payload items may live in subfolders (doc\img): mirror the
        # directory structure in the staged wrapper.
        $itemTarget = Join-Path -Path $wrapper -ChildPath $item
        $itemTargetDir = Split-Path -Path $itemTarget -Parent
        if (-not (Test-Path -LiteralPath $itemTargetDir -PathType Container)) {
            New-Item -Path $itemTargetDir -ItemType Directory -Force | Out-Null
        }
        Copy-Item -LiteralPath (Join-Path -Path $repoRoot -ChildPath $item) `
            -Destination $itemTarget -Force
    }
    # Under -WhatIf the staging tree was never actually created; fall back
    # to the manifest count so the summary does not crash on a dry run.
    if (Test-Path -LiteralPath $wrapper) {
        $stagedFiles = @(Get-ChildItem -LiteralPath $wrapper -Recurse -File)
    } else {
        $stagedFiles = @($requiredItems)
    }

    New-Item -Path $OutputPath -ItemType Directory -Force | Out-Null
    $archivePath = Join-Path -Path $OutputPath -ChildPath "$addonName-$Version.zip"

    if ($PSCmdlet.ShouldProcess($archivePath, 'create versioned archive')) {
        Compress-Archive -Path $wrapper -DestinationPath $archivePath -Force
    } else {
        return
    }
} finally {
    if (Test-Path -LiteralPath $stagingRoot) {
        Remove-Item -LiteralPath $stagingRoot -Recurse -Force
    }
}

$zipSizeKb = [Math]::Round((Get-Item -LiteralPath $archivePath).Length / 1KB, 1)
Write-Host "Packed $addonName $Version -> '$archivePath'" -ForegroundColor Green
Write-Host "  Files staged: $($stagedFiles.Count)  Size: $zipSizeKb KB" -ForegroundColor Green
Write-Host "Recipient install paths:" -ForegroundColor Green
Write-Host "  1. Extract the zip into the client's Interface\AddOns\ folder - $addonName\ lands in place."
Write-Host "  2. Extract anywhere and run the bundled install.ps1 from the $addonName\ folder."
