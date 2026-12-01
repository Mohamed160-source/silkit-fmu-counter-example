# Build CounterSender.fmu and CounterReceiver.fmu on Windows (x64).
# If prebuilt/ already contains a Linux .so, it is kept in the new FMU.

$ErrorActionPreference = "Stop"
$Root = Split-Path -Parent (Split-Path -Parent $MyInvocation.MyCommand.Path)
Set-Location $Root

function Require-Command([string]$Name) {
    if (-not (Get-Command $Name -ErrorAction SilentlyContinue)) {
        throw "Required command '$Name' was not found on PATH."
    }
}

Require-Command cmake

$BuildDir = Join-Path $Root "build"
cmake -S $Root -B $BuildDir -DCMAKE_BUILD_TYPE=Release
if ($LASTEXITCODE -ne 0) { throw "CMake configure failed." }
cmake --build $BuildDir --config Release --parallel
if ($LASTEXITCODE -ne 0) { throw "CMake build failed." }

function Find-BuiltBinary([string]$Name, [string]$Extension) {
    $candidates = @(
        (Join-Path $BuildDir "$Name$Extension"),
        (Join-Path $BuildDir "Release\$Name$Extension"),
        (Join-Path $BuildDir "MinSizeRel\$Name$Extension"),
        (Join-Path $BuildDir "RelWithDebInfo\$Name$Extension")
    )
    foreach ($candidate in $candidates) {
        if (Test-Path $candidate) { return (Resolve-Path $candidate).Path }
    }
    $found = Get-ChildItem -Path $BuildDir -Recurse -Filter "$Name$Extension" -File |
        Where-Object { $_.FullName -notmatch '\\staging\\' } |
        Select-Object -First 1
    if ($found) { return $found.FullName }
    throw "Could not find $Name$Extension under $BuildDir"
}

function Extract-LinuxBinary([string]$FmuPath, [string]$Name) {
    if (-not (Test-Path $FmuPath)) { return $null }
    $tmp = Join-Path ([System.IO.Path]::GetTempPath()) ("fmu-linux-" + [guid]::NewGuid().ToString("N"))
    New-Item -ItemType Directory -Path $tmp | Out-Null
    $zip = Join-Path $tmp "archive.zip"
    Copy-Item $FmuPath $zip
    Expand-Archive -Path $zip -DestinationPath (Join-Path $tmp "unzipped") -Force
    $so = Get-ChildItem -Path (Join-Path $tmp "unzipped") -Recurse -Filter "$Name.so" -File |
        Select-Object -First 1
    if (-not $so) {
        Remove-Item $tmp -Recurse -Force
        return $null
    }
    $kept = Join-Path $BuildDir "linux-from-prebuilt"
    New-Item -ItemType Directory -Force -Path $kept | Out-Null
    $dest = Join-Path $kept "$Name.so"
    Copy-Item $so.FullName $dest -Force
    Remove-Item $tmp -Recurse -Force
    return $dest
}

function Package-Fmu([string]$Name, [string]$ModelSource, [string]$WindowsDll, [string]$LinuxSo) {
    $args = @(
        "-DNAME=$Name",
        "-DXML=$(Join-Path $Root "fmus\$Name\modelDescription.xml")",
        "-DSTAGING=$(Join-Path $BuildDir "staging-merge\$Name")",
        "-DSOURCE_DIR=$Root",
        "-DMODEL_SOURCE=$(Join-Path $Root $ModelSource)",
        "-DLIB_WINDOWS=$WindowsDll"
    )
    if ($LinuxSo) { $args += "-DLIB_LINUX=$LinuxSo" }
    foreach ($out in @(
            (Join-Path $BuildDir "$Name.fmu"),
            (Join-Path $Root "prebuilt\$Name.fmu"))) {
        & cmake @args "-DOUT=$out" -P (Join-Path $Root "cmake\package_fmu.cmake")
        if ($LASTEXITCODE -ne 0) { throw "Failed to package $out" }
    }
}

New-Item -ItemType Directory -Force -Path (Join-Path $Root "prebuilt") | Out-Null
foreach ($pair in @(
        @{ Name = "CounterSender"; Source = "fmus\CounterSender\sender.c" },
        @{ Name = "CounterReceiver"; Source = "fmus\CounterReceiver\receiver.c" })) {
    $dll = Find-BuiltBinary $pair.Name ".dll"
    $linux = Extract-LinuxBinary (Join-Path $Root "prebuilt\$($pair.Name).fmu") $pair.Name
    Package-Fmu $pair.Name $pair.Source $dll $linux
}

Write-Host "FMUs:"
Get-ChildItem (Join-Path $Root "prebuilt\*.fmu"), (Join-Path $BuildDir "*.fmu") | Format-Table Name, Length, FullName
