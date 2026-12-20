#Requires -Version 5.1
<#
.SYNOPSIS
    Installs the DressForTheOccasion addon into a Forever client's AddOns
    folder, replacing any existing install.

.DESCRIPTION
    Resolves the Forever client's AddOns folder automatically (Blizzard
    registry keys, then well-known install roots), clean-replaces any
    existing DressForTheOccasion folder there, and copies the payload.
    Packaging tooling never lands in the installed folder. The script
    refuses to clean-replace its own repository: the development checkout
    lives inside AddOns already, so wiping it would delete the git history.

.EXAMPLE
    .\install.ps1

    Installs to the auto-detected Forever AddOns folder.

.EXAMPLE
    .\install.ps1 -Destination 'C:\Program Files (x86)\World of Warcraft\_forever_\Interface\AddOns'

    Installs to an explicit destination.

.EXAMPLE
    .\install.ps1 -WhatIf

    Dry run: prints what would happen and touches nothing.
#>
[System.Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSAvoidUsingWriteHost', '', Justification = 'Installer reports colour-coded status to the operator.')]
[CmdletBinding(SupportsShouldProcess)]
param(
    # The destination AddOns folder. By default it is resolved from the
    # Blizzard registry install path (<InstallPath>\_forever_\Interface\AddOns).
    [Parameter()]
    # The default value is $null: the script resolves it from the registry.
    [ValidateScript({ if ($_) { Test-Path -LiteralPath $_ -PathType Container } else { $true } })]
    [AllowEmptyString()]
    [string]$Destination
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

# Payload: everything the installed addon needs. Packaging tooling (the
# distribution scripts) stays out of the installed folder by design.
# NOTE: keep this list in sync with pack.ps1 and cleanup.ps1.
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

function Test-PathWritable {
    # Write-probe, not ACL inspection: an actual create/delete is ground
    # truth for writability. Probes must stay silent and genuine under
    # -WhatIf, hence -WhatIf:$false -Confirm:$false.
    param([string]$Path)

    $probe = Join-Path -Path $Path -ChildPath ([System.IO.Path]::GetRandomFileName())
    try {
        New-Item -Path $probe -ItemType File -ErrorAction Stop -WhatIf:$false -Confirm:$false | Out-Null
        Remove-Item -LiteralPath $probe -Force -WhatIf:$false -Confirm:$false
        return $true
    } catch {
        return $false
    } finally {
        if (Test-Path -LiteralPath $probe) {
            Remove-Item -LiteralPath $probe -Force -WhatIf:$false -Confirm:$false
        }
    }
}

function Get-DefaultAddOnsPath {
    # Resolve the Forever client's AddOns folder. Blizzard registry keys
    # first (some clients register, this one may not), then well-known
    # install roots. Returns $null when nothing usable is found.
    $registryKeys = @(
        'HKLM:\SOFTWARE\WOW6432Node\Blizzard Entertainment\World of Warcraft',
        'HKLM:\SOFTWARE\Blizzard Entertainment\World of Warcraft'
    )
    $installRoots = @()
    foreach ($key in $registryKeys) {
        if (-not (Test-Path -LiteralPath $key)) { continue }
        $installPath = (Get-ItemProperty -LiteralPath $key -ErrorAction SilentlyContinue).InstallPath
        if (-not $installPath) { continue }
        $installRoots += $installPath.Trim('"', ' ')
    }
    $installRoots += @(
        "$env:ProgramFiles (x86)\World of Warcraft",
        "$env:ProgramFiles\World of Warcraft"
    )
    foreach ($root in ($installRoots | Select-Object -Unique)) {
        $candidate = Join-Path -Path $root -ChildPath '_forever_\Interface\AddOns'
        if (Test-Path -LiteralPath $candidate -PathType Container) {
            return $candidate
        }
        Write-Verbose "No _forever_\Interface\AddOns under '$root'."
    }
    return $null
}

# --- Payload validation: throw with the full missing list before touching
# --- any destination.
$missing = @(foreach ($item in $payloadItems) {
    if (-not (Test-Path -LiteralPath (Join-Path -Path $repoRoot -ChildPath $item))) { $item }
})
if ($missing.Count -gt 0) {
    throw "Missing payload item(s) in '$repoRoot': $($missing -join ', ')"
}

# --- Destination resolution.
if (-not $Destination) {
    $Destination = Get-DefaultAddOnsPath
    if (-not $Destination) {
        throw @"
Could not resolve the Forever addon path automatically.

Run this script again with an explicit destination, e.g.:

    .\install.ps1 -Destination 'C:\Program Files (x86)\World of Warcraft\_forever_\Interface\AddOns'

The payload that would be installed is:
$($payloadItems -join ', ')
"@
    }
}

$targetFolder = Join-Path -Path $Destination -ChildPath $addonName

# --- Guard: refuse to clean-replace the in-place development repository.
# --- The repo lives inside AddOns already; wiping it would delete the git
# --- history and packaging tooling.
$repoRootResolved = (Resolve-Path -LiteralPath $repoRoot).Path
$targetResolved = (Join-Path -Path (Resolve-Path -LiteralPath $Destination).Path -ChildPath $addonName)
if ($targetResolved -ieq $repoRootResolved) {
    throw @"
The resolved destination is this repository itself ('$repoRootResolved').

Installing would delete the git repository and packaging tooling. This is
the development checkout -- the addon is already in place here. To install
into a different client, pass its AddOns path explicitly:

    .\install.ps1 -Destination '<other client>\Interface\AddOns'
"@
}

$existing = Test-Path -LiteralPath $targetFolder -PathType Container
$action = if ($existing) {
    "replace existing folder and install $addonName payload"
} else {
    "install $addonName payload"
}

# --- Single ShouldProcess gate for every mutation.
if (-not $PSCmdlet.ShouldProcess($targetFolder, $action)) {
    return
}

if ($existing) {
    # Clean replace: no stale files survive an upgrade.
    Remove-Item -LiteralPath $targetFolder -Recurse -Force
}
New-Item -Path $targetFolder -ItemType Directory -Force | Out-Null

foreach ($item in $payloadItems) {
    # Payload items may live in subfolders (doc\img): create the item's
    # destination directory before copying. The variable is deliberately not
    # named $destination -- that would collide with this script's validated
    # $Destination parameter and re-trigger its ValidateScript on assignment.
    $itemTarget = Join-Path -Path $targetFolder -ChildPath $item
    $itemTargetDir = Split-Path -Path $itemTarget -Parent
    if (-not (Test-Path -LiteralPath $itemTargetDir -PathType Container)) {
        New-Item -Path $itemTargetDir -ItemType Directory -Force | Out-Null
    }
    Copy-Item -LiteralPath (Join-Path -Path $repoRoot -ChildPath $item) `
        -Destination $itemTarget -Force
}

# --- Post-copy verification and summary.
$installedFiles = @(Get-ChildItem -LiteralPath $targetFolder -Recurse -File)
foreach ($item in $payloadItems) {
    if (-not (Test-Path -LiteralPath (Join-Path -Path $targetFolder -ChildPath $item))) {
        throw "Verification failed: '$item' is missing from '$targetFolder' after copy."
    }
}

Write-Host "Installed $addonName to '$targetFolder' ($($installedFiles.Count) files)." -ForegroundColor Green
Write-Host "Restart the WoW client or run /reload to load the addon." -ForegroundColor Green
