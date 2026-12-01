# Download SIL Kit for Windows and the cross-platform FMU Importer into third_party/dist.

$ErrorActionPreference = "Stop"
$Root = Split-Path -Parent (Split-Path -Parent $MyInvocation.MyCommand.Path)
$Dest = Join-Path $Root "third_party\dist"
$SilKitVersion = "5.0.8"
$ImporterVersion = "1.8.1"
New-Item -ItemType Directory -Force -Path $Dest | Out-Null

function Get-Sha256([string]$Path) {
    return (Get-FileHash -Algorithm SHA256 -Path $Path).Hash.ToLowerInvariant()
}

function Download-Checked([string]$Url, [string]$OutFile, [string]$ExpectedSha) {
    Write-Host "Downloading $Url"
    Invoke-WebRequest -Uri $Url -OutFile $OutFile
    $got = Get-Sha256 $OutFile
    if ($got -ne $ExpectedSha) {
        throw "Checksum mismatch for $OutFile.`n  expected $ExpectedSha`n  got      $got"
    }
}

$tmp = Join-Path ([System.IO.Path]::GetTempPath()) ("silkit-fmu-deps-" + [guid]::NewGuid().ToString("N"))
New-Item -ItemType Directory -Path $tmp | Out-Null
try {
    $registry = Get-ChildItem -Path (Join-Path $Dest "sil-kit") -Recurse -Filter "sil-kit-registry.exe" -File -ErrorAction SilentlyContinue |
        Select-Object -First 1
    if (-not $registry) {
        $zip = Join-Path $tmp "silkit.zip"
        Download-Checked `
            "https://github.com/vectorgrp/sil-kit/releases/download/v$SilKitVersion/SilKit-$SilKitVersion-Win-x86_64-VS2019.zip" `
            $zip `
            "80b4e34f7f322805f83ada410b25672bc74ec5c96871cf9865fde0cb8b114412"
        $silkitDest = Join-Path $Dest "sil-kit"
        if (Test-Path $silkitDest) { Remove-Item $silkitDest -Recurse -Force }
        New-Item -ItemType Directory -Path $silkitDest | Out-Null
        Expand-Archive -Path $zip -DestinationPath $silkitDest -Force
    }

    $importer = Get-ChildItem -Path (Join-Path $Dest "fmu-importer") -Recurse -Filter "FmuImporter.exe" -File -ErrorAction SilentlyContinue |
        Select-Object -First 1
    if (-not $importer) {
        $zip = Join-Path $tmp "importer.zip"
        Download-Checked `
            "https://github.com/vectorgrp/sil-kit-fmu-importer/releases/download/v$ImporterVersion/SilKitFmuImporter-$ImporterVersion-xPlatform-x64.zip" `
            $zip `
            "6e65344db0e85bbc4ba6ff55c8bf68a0e415270187b4c5422ce4f9d1d00bafd7"
        $importerDest = Join-Path $Dest "fmu-importer"
        if (Test-Path $importerDest) { Remove-Item $importerDest -Recurse -Force }
        New-Item -ItemType Directory -Path $importerDest | Out-Null
        Expand-Archive -Path $zip -DestinationPath $importerDest -Force
    }
}
finally {
    Remove-Item $tmp -Recurse -Force -ErrorAction SilentlyContinue
}

Write-Host "Downloaded into $Dest"
Write-Host "Install the .NET 10 runtime if 'dotnet --list-runtimes' does not show Microsoft.NETCore.App 10.x."
