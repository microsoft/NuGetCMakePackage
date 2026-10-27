# Copyright (c) Microsoft Corporation.
# Licensed under the MIT License.

<#
.SYNOPSIS
    Updates nunuget.pin.json to a published NuNuGet GitHub release.

.DESCRIPTION
    Downloads (or reads) the release's NuNuGet packages and SHA256SUMS.txt, verifies that every package matches its
    published checksum and carries a valid Microsoft NuGet signature, and then rewrites nunuget.pin.json with the
    release version and per-RID package hashes consumed by ensure_nunuget() in CMakeLists.txt.

.PARAMETER Tag
    The release tag, in the form 'nunuget-v<version>'.

.PARAMETER AssetRoot
    Folder that already contains the release assets. When omitted, the assets are downloaded with the GitHub CLI.

.PARAMETER Repository
    The GitHub repository that hosts the release.

.PARAMETER PinPath
    The pin file to update.
#>
[CmdletBinding()]
param(
    [Parameter(Mandatory)]
    [string]$Tag,

    [string]$AssetRoot,

    [string]$Repository = 'microsoft/NuGetCMakePackage',

    [string]$PinPath = (Join-Path $PSScriptRoot '..' '..' 'nunuget.pin.json')
)

Set-StrictMode -Version 2.0
$ErrorActionPreference = 'Stop'

# RIDs that ensure_nunuget() can download; each must be present in every release.
$requiredRids = @('linux-arm64', 'linux-x64', 'osx-arm64', 'win-arm64', 'win-x64', 'win-x86')
$expectedSigner = 'Microsoft Corporation'

if ($Tag -notmatch '^nunuget-v(?<version>\d+\.\d+\.\d+(?:-[0-9A-Za-z.-]+)?)$') {
    throw "Tag '$Tag' is not a NuNuGet release tag (expected 'nunuget-v<major>.<minor>.<patch>[-<prerelease>]')."
}
$version = $Matches['version']
if ($version -match '-g[0-9a-f]{7,40}$') {
    throw "Version '$version' contains a commit id; only public NuNuGet releases may be pinned."
}
$packageNamePattern = "^Microsoft\.NuNuGet(?:\.(?<rid>[a-z]+-[a-z0-9]+))?\.$([regex]::Escape($version))\.nupkg$"

if (-not $AssetRoot) {
    $AssetRoot = Join-Path ([System.IO.Path]::GetTempPath()) "nunuget-$version-$([guid]::NewGuid().ToString('N'))"
    New-Item -ItemType Directory -Path $AssetRoot | Out-Null
    & gh release download $Tag --repo $Repository --dir $AssetRoot --pattern 'Microsoft.NuNuGet*.nupkg' --pattern 'SHA256SUMS.txt'
    if ($LASTEXITCODE -ne 0) {
        throw "Failed to download assets for release '$Tag' from '$Repository' (exit code $LASTEXITCODE)."
    }
}

$checksumPath = Join-Path $AssetRoot 'SHA256SUMS.txt'
if (-not (Test-Path -LiteralPath $checksumPath -PathType Leaf)) {
    throw "Release '$Tag' does not include SHA256SUMS.txt."
}

$publishedHashes = @{}
foreach ($line in Get-Content -LiteralPath $checksumPath) {
    if ([string]::IsNullOrWhiteSpace($line)) {
        continue
    }
    if ($line -notmatch '^(?<hash>[0-9a-fA-F]{64}) [ *](?<file>\S+)$') {
        throw "Unrecognized SHA256SUMS.txt line: '$line'."
    }
    $publishedHashes[$Matches['file']] = $Matches['hash'].ToLowerInvariant()
}

$ridHashes = [ordered]@{}
foreach ($fileName in ($publishedHashes.Keys | Sort-Object)) {
    if ($fileName -notmatch $packageNamePattern) {
        throw "SHA256SUMS.txt lists '$fileName', which is not a NuNuGet $version package."
    }
    $rid = if ($Matches.ContainsKey('rid')) { $Matches['rid'] } else { $null }

    $packagePath = Join-Path $AssetRoot $fileName
    if (-not (Test-Path -LiteralPath $packagePath -PathType Leaf)) {
        throw "Release asset '$fileName' listed in SHA256SUMS.txt was not found."
    }

    $actualHash = (Get-FileHash -LiteralPath $packagePath -Algorithm SHA256).Hash.ToLowerInvariant()
    if ($actualHash -ne $publishedHashes[$fileName]) {
        throw "SHA-256 mismatch for '$fileName': published $($publishedHashes[$fileName]), downloaded $actualHash."
    }

    $verifyOutput = & dotnet nuget verify --all $packagePath --verbosity normal 2>&1 | Out-String
    if ($LASTEXITCODE -ne 0) {
        throw "NuGet signature verification failed for '$fileName':`n$verifyOutput"
    }
    if ($verifyOutput -notmatch "Subject Name: CN=$([regex]::Escape($expectedSigner))\b") {
        throw "'$fileName' is not signed by '$expectedSigner':`n$verifyOutput"
    }

    if ($rid) {
        $ridHashes[$rid] = $actualHash
    }
    Write-Host "Verified $fileName ($actualHash)"
}

foreach ($requiredRid in $requiredRids) {
    if (-not $ridHashes.Contains($requiredRid)) {
        throw "Release '$Tag' is missing the required '$requiredRid' package."
    }
}

$pin = [ordered]@{
    version = $version
    sha256  = $ridHashes
}
$newContent = ($pin | ConvertTo-Json -Depth 3).Replace("`r`n", "`n") + "`n"
$oldContent = if (Test-Path -LiteralPath $PinPath) { [System.IO.File]::ReadAllText($PinPath) } else { '' }
$changed = $newContent -ne $oldContent
if ($changed) {
    [System.IO.File]::WriteAllText($PinPath, $newContent, [System.Text.UTF8Encoding]::new($false))
    Write-Host "Updated '$PinPath' to NuNuGet $version."
}
else {
    Write-Host "'$PinPath' already pins NuNuGet $version."
}

if ($env:GITHUB_OUTPUT) {
    Add-Content -LiteralPath $env:GITHUB_OUTPUT -Value "version=$version"
    Add-Content -LiteralPath $env:GITHUB_OUTPUT -Value "changed=$($changed.ToString().ToLowerInvariant())"
}
return 0
