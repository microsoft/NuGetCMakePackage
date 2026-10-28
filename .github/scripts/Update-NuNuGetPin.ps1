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

.PARAMETER WaitTimeoutSeconds
    How long to wait for the release to list every expected asset as fully uploaded before downloading. The release
    can be published before its assets finish uploading, so the 'release: published' event may arrive early.

.PARAMETER PollIntervalSeconds
    How often to re-check the release assets while waiting.

.PARAMETER AllowDowngrade
    Allow pinning a version that is older than the version currently in the pin file.

.PARAMETER AllowedSignerIssuers
    Distinguished names of the public certificate authorities allowed to issue the Microsoft Corporation NuGet author
    signing certificate. These are the issuer names that 'dotnet nuget verify' reports for any Microsoft-signed package.
#>
[CmdletBinding()]
param(
    [Parameter(Mandatory)]
    [string]$Tag,

    [string]$AssetRoot,

    [string]$Repository = 'microsoft/NuGetCMakePackage',

    [string]$PinPath = (Join-Path $PSScriptRoot '..' '..' 'nunuget.pin.json'),

    [ValidateRange(0, 7200)]
    [int]$WaitTimeoutSeconds = 1800,

    [ValidateRange(1, 600)]
    [int]$PollIntervalSeconds = 30,

    [switch]$AllowDowngrade,

    [ValidateNotNullOrEmpty()]
    [string[]]$AllowedSignerIssuers = @('CN=DigiCert Trusted G4 Code Signing RSA4096 SHA384 2021 CA1, O="DigiCert, Inc.", C=US')
)

Set-StrictMode -Version 2.0
$ErrorActionPreference = 'Stop'

# RIDs that ensure_nunuget() can download; each must be present in every release.
$requiredRids = @('linux-arm64', 'linux-x64', 'osx-arm64', 'win-arm64', 'win-x64', 'win-x86')
$expectedSignerSubject = 'CN=Microsoft Corporation, O=Microsoft Corporation, L=Redmond, S=Washington, C=US'

# Compares two SemVer 2.0 versions (without build metadata); returns a negative, zero, or positive number.
function Compare-SemanticVersion([string]$Left, [string]$Right) {
    $leftCore, $leftLabel = $Left.Split('-', 2)
    $rightCore, $rightLabel = $Right.Split('-', 2)
    $leftNumbers = @($leftCore.Split('.') | ForEach-Object { [long]$_ })
    $rightNumbers = @($rightCore.Split('.') | ForEach-Object { [long]$_ })
    for ($i = 0; $i -lt 3; $i++) {
        if ($leftNumbers[$i] -ne $rightNumbers[$i]) {
            return [Math]::Sign($leftNumbers[$i] - $rightNumbers[$i])
        }
    }
    if (-not $leftLabel -and -not $rightLabel) { return 0 }
    if (-not $leftLabel) { return 1 }
    if (-not $rightLabel) { return -1 }

    $leftParts = $leftLabel.Split('.')
    $rightParts = $rightLabel.Split('.')
    for ($i = 0; $i -lt [Math]::Min($leftParts.Count, $rightParts.Count); $i++) {
        $leftIsNumber = $leftParts[$i] -match '^\d+$'
        $rightIsNumber = $rightParts[$i] -match '^\d+$'
        $result = if ($leftIsNumber -and $rightIsNumber) {
            [Math]::Sign([long]$leftParts[$i] - [long]$rightParts[$i])
        }
        elseif ($leftIsNumber) { -1 }
        elseif ($rightIsNumber) { 1 }
        else { [Math]::Sign([string]::CompareOrdinal($leftParts[$i], $rightParts[$i])) }
        if ($result -ne 0) { return $result }
    }
    return [Math]::Sign($leftParts.Count - $rightParts.Count)
}

if ($Tag -notmatch '^nunuget-v(?<version>\d+\.\d+\.\d+(?:-[0-9A-Za-z.-]+)?)$') {
    throw "Tag '$Tag' is not a NuNuGet release tag (expected 'nunuget-v<major>.<minor>.<patch>[-<prerelease>]')."
}
$version = $Matches['version']
if ($version -match '[-.]g[0-9a-f]{7,40}$') {
    throw "Version '$version' contains a commit id; only public NuNuGet releases may be pinned."
}
Add-Type -AssemblyName System.IO.Compression.FileSystem
$packageNamePattern = "^Microsoft\.NuNuGet(?:\.(?<rid>[a-z]+-[a-z0-9]+))?\.$([regex]::Escape($version))\.nupkg$"

if (Test-Path -LiteralPath $PinPath -PathType Leaf) {
    $pinnedVersion = (Get-Content -Raw -LiteralPath $PinPath | ConvertFrom-Json).version
    if ((Compare-SemanticVersion $version $pinnedVersion) -lt 0) {
        if (-not $AllowDowngrade) {
            throw "Release '$Tag' ($version) is older than the pinned version $pinnedVersion. Use -AllowDowngrade to pin it anyway."
        }
        Write-Warning "Downgrading the NuNuGet pin from $pinnedVersion to $version."
    }
}

if (-not $AssetRoot) {
    $expectedAssets = @('SHA256SUMS.txt', "Microsoft.NuNuGet.$version.nupkg") +
        @($requiredRids | ForEach-Object { "Microsoft.NuNuGet.$_.$version.nupkg" })
    $deadline = [DateTime]::UtcNow.AddSeconds($WaitTimeoutSeconds)
    while ($true) {
        $pending = $expectedAssets
        $releaseJson = & gh release view $Tag --repo $Repository --json assets 2>&1 | Out-String
        if ($LASTEXITCODE -eq 0) {
            $assets = @(($releaseJson | ConvertFrom-Json).assets)
            $uploaded = @($assets | Where-Object { $_.state -eq 'uploaded' } | ForEach-Object { $_.name })
            $inProgress = @($assets | Where-Object { $_.state -ne 'uploaded' } | ForEach-Object { $_.name })
            $pending = @(@($expectedAssets | Where-Object { $uploaded -notcontains $_ }) + $inProgress |
                Sort-Object -Unique)
            if ($pending.Count -eq 0) {
                break
            }
        }
        else {
            Write-Host "Release '$Tag' is not readable yet: $($releaseJson.Trim())"
        }

        if ([DateTime]::UtcNow -ge $deadline) {
            throw "Timed out after $WaitTimeoutSeconds seconds waiting for release '$Tag' assets: $($pending -join ', ')."
        }
        Write-Host "Waiting for release '$Tag' assets: $($pending -join ', ')"
        Start-Sleep -Seconds $PollIntervalSeconds
    }
    Write-Host "All expected assets for release '$Tag' are uploaded."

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

    # File names are not covered by the signature, so check the signed nuspec identity and payload layout.
    $expectedId = if ($rid) { "Microsoft.NuNuGet.$rid" } else { 'Microsoft.NuNuGet' }
    $zip = [System.IO.Compression.ZipFile]::OpenRead($packagePath)
    try {
        $entryNames = @($zip.Entries | ForEach-Object { $_.FullName })
        $nuspecEntries = @($zip.Entries | Where-Object { $_.FullName -notmatch '[/\\]' -and $_.FullName -like '*.nuspec' })
        if ($nuspecEntries.Count -ne 1) {
            throw "'$fileName' must contain exactly one root .nuspec, found $($nuspecEntries.Count)."
        }
        $reader = [System.IO.StreamReader]::new($nuspecEntries[0].Open())
        try {
            $nuspec = [xml]$reader.ReadToEnd()
        }
        finally {
            $reader.Dispose()
        }
    }
    finally {
        $zip.Dispose()
    }
    $metadata = $nuspec.DocumentElement.SelectSingleNode("*[local-name()='metadata']")
    $packageId = if ($metadata) { $metadata.SelectSingleNode("*[local-name()='id']") } else { $null }
    $packageVersion = if ($metadata) { $metadata.SelectSingleNode("*[local-name()='version']") } else { $null }
    if (-not $packageId -or $packageId.InnerText.Trim() -ne $expectedId) {
        throw "'$fileName' has package id '$(if ($packageId) { $packageId.InnerText })', expected '$expectedId'."
    }
    if (-not $packageVersion -or $packageVersion.InnerText.Trim() -ne $version) {
        throw "'$fileName' has package version '$(if ($packageVersion) { $packageVersion.InnerText })', expected '$version'."
    }
    if ($rid) {
        $executable = if ($rid.StartsWith('win-')) { 'NuNuGet.exe' } else { 'NuNuGet' }
        if ($entryNames -notcontains "tools/any/$rid/$executable") {
            throw "'$fileName' does not contain tools/any/$rid/$executable."
        }
    }

    $verifyOutput = & dotnet nuget verify --all $packagePath --verbosity normal 2>&1 | Out-String
    if ($LASTEXITCODE -ne 0) {
        throw "NuGet signature verification failed for '$fileName':`n$verifyOutput"
    }
    # Check the author signing certificate, which 'dotnet nuget verify' lists first after the author signature
    # type and before the timestamp certificate.
    $verifyLines = @($verifyOutput -split '\r?\n' | ForEach-Object { $_.Trim() })
    $authorIndex = [Array]::IndexOf($verifyLines, 'Signature type: Author')
    if ($authorIndex -lt 0) {
        throw "'$fileName' has no author signature:`n$verifyOutput"
    }
    $authorLines = $verifyLines[($authorIndex + 1)..($verifyLines.Count - 1)]
    $signerSubject = @($authorLines | Where-Object { $_.StartsWith('Subject Name: ') } | Select-Object -First 1)
    $signerIssuer = @($authorLines | Where-Object { $_.StartsWith('Issued by: ') } | Select-Object -First 1)
    if ($signerSubject.Count -eq 0 -or $signerSubject[0].Substring(14) -ne $expectedSignerSubject) {
        throw "'$fileName' is not author-signed by '$expectedSignerSubject':`n$verifyOutput"
    }
    if ($signerIssuer.Count -eq 0 -or $AllowedSignerIssuers -notcontains $signerIssuer[0].Substring(11)) {
        throw "'$fileName' signing certificate was not issued by an allowed certificate authority ($($AllowedSignerIssuers -join '; ')):`n$verifyOutput"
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
