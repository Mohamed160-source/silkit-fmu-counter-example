# Start sil-kit-registry, both FMU Importer processes, and sil-kit-system-controller.
# StopTime in the importer YAML ends the run. Logs are written to logs/.

$ErrorActionPreference = "Stop"
$Root = Split-Path -Parent (Split-Path -Parent $MyInvocation.MyCommand.Path)
Set-Location $Root

if (-not $env:SENDER_CONFIG) { $env:SENDER_CONFIG = Join-Path $Root "config\Sender.importer.yaml" }
if (-not $env:RECEIVER_CONFIG) { $env:RECEIVER_CONFIG = Join-Path $Root "config\Receiver.importer.yaml" }
if (-not $env:SENDER_SYNC) { $env:SENDER_SYNC = "synchronized" }
if (-not $env:RECEIVER_SYNC) { $env:RECEIVER_SYNC = "synchronized" }
if (-not $env:EXTRA_RECEIVER) { $env:EXTRA_RECEIVER = "0" }
if (-not $env:EXTRA_RECEIVER_CONFIG) { $env:EXTRA_RECEIVER_CONFIG = $env:RECEIVER_CONFIG }
if (-not $env:EXTRA_RECEIVER_SYNC) { $env:EXTRA_RECEIVER_SYNC = $env:RECEIVER_SYNC }
if (-not $env:REGISTRY_PORT) { $env:REGISTRY_PORT = "8500" }
if (-not $env:LOG_DIR) { $env:LOG_DIR = Join-Path $Root "logs" }
if (-not $env:WAIT_SECONDS) { $env:WAIT_SECONDS = "45" }

function Pick-Fmu([string]$Name, [string]$Override) {
    if ($Override -and (Test-Path $Override)) { return (Resolve-Path $Override).Path }
    $candidates = @(
        (Join-Path $Root "build\$Name.fmu"),
        (Join-Path $Root "build\Release\$Name.fmu"),
        (Join-Path $Root "prebuilt\$Name.fmu")
    )
    foreach ($candidate in $candidates) {
        if (Test-Path $candidate) { return (Resolve-Path $candidate).Path }
    }
    throw "$Name.fmu was not found. Run scripts\build.ps1 or use prebuilt\."
}

function Find-Tool([string]$FileName, [string[]]$Roots) {
    foreach ($root in $Roots) {
        if (-not $root) { continue }
        if (Test-Path $root -PathType Leaf) { return (Resolve-Path $root).Path }
        if (Test-Path $root -PathType Container) {
            $hit = Get-ChildItem -Path $root -Recurse -Filter $FileName -File -ErrorAction SilentlyContinue |
                Select-Object -First 1
            if ($hit) { return $hit.FullName }
        }
    }
    $cmd = Get-Command $FileName -ErrorAction SilentlyContinue
    if ($cmd) { return $cmd.Source }
    return $null
}

function Test-PortOpen([int]$Port) {
    $client = New-Object System.Net.Sockets.TcpClient
    try {
        $iar = $client.BeginConnect("127.0.0.1", $Port, $null, $null)
        $ok = $iar.AsyncWaitHandle.WaitOne(200, $false)
        if (-not $ok) { return $false }
        $client.EndConnect($iar)
        return $true
    }
    catch {
        return $false
    }
    finally {
        $client.Close()
    }
}

function Start-Logged([string]$FilePath, [string[]]$ArgumentList, [string]$LogPath) {
    $psi = New-Object System.Diagnostics.ProcessStartInfo
    $psi.FileName = $FilePath
    $psi.Arguments = ($ArgumentList | ForEach-Object {
            if ($_ -match '[\s"]') { '"' + ($_ -replace '"', '\"') + '"' } else { $_ }
        }) -join " "
    $psi.WorkingDirectory = $Root
    $psi.UseShellExecute = $false
    $psi.RedirectStandardOutput = $true
    $psi.RedirectStandardError = $true
    $psi.CreateNoWindow = $true
    $proc = New-Object System.Diagnostics.Process
    $proc.StartInfo = $psi
    $proc.Start() | Out-Null
    $outTask = $proc.StandardOutput.ReadToEndAsync()
    $errTask = $proc.StandardError.ReadToEndAsync()
    return [pscustomobject]@{
        Process = $proc
        OutTask = $outTask
        ErrTask = $errTask
        LogPath = $LogPath
    }
}

function Close-Logged($Started) {
    $stdout = $Started.OutTask.GetAwaiter().GetResult()
    $stderr = $Started.ErrTask.GetAwaiter().GetResult()
    Set-Content -Path $Started.LogPath -Value ($stdout + $stderr) -Encoding utf8
}

$senderFmu = Pick-Fmu "CounterSender" $env:SENDER_FMU
$receiverFmu = Pick-Fmu "CounterReceiver" $env:RECEIVER_FMU

$searchRoots = @((Join-Path $Root "third_party\dist\sil-kit"))
if ($env:SILKIT_HOME) { $searchRoots = @($env:SILKIT_HOME) + $searchRoots }
$registry = Find-Tool "sil-kit-registry.exe" ($(if ($env:SILKIT_REGISTRY) { @($env:SILKIT_REGISTRY) } else { @() }) + $searchRoots)
$controller = Find-Tool "sil-kit-system-controller.exe" ($(if ($env:SILKIT_SYSTEM_CONTROLLER) { @($env:SILKIT_SYSTEM_CONTROLLER) } else { @() }) + $searchRoots)
$importerRoots = @((Join-Path $Root "third_party\dist\fmu-importer"))
if ($env:FMU_IMPORTER_HOME) { $importerRoots = @($env:FMU_IMPORTER_HOME) + $importerRoots }
$importer = Find-Tool "FmuImporter.exe" ($(if ($env:FMU_IMPORTER) { @($env:FMU_IMPORTER) } else { @() }) + $importerRoots)

if (-not $registry -or -not $controller -or -not $importer) {
    throw @"
Could not find SIL Kit or the FMU Importer.
  registry:   $registry
  controller: $controller
  importer:   $importer
Run scripts\fetch-deps.ps1, or set SILKIT_HOME and FMU_IMPORTER.
"@
}

New-Item -ItemType Directory -Force -Path $env:LOG_DIR | Out-Null
Get-ChildItem $env:LOG_DIR -Filter *.log -ErrorAction SilentlyContinue | Remove-Item -Force

$port = [int]$env:REGISTRY_PORT
if (Test-PortOpen $port) {
    throw "Port $port is already in use. Set REGISTRY_PORT to a free port."
}

$silkitConfig = Join-Path $env:LOG_DIR "Config.silkit.yaml"
(Get-Content (Join-Path $Root "config\Config.silkit.yaml") -Raw).Replace(
    "silkit://localhost:8500", "silkit://localhost:$port") | Set-Content -Path $silkitConfig -Encoding ascii

$started = @()
try {
    Write-Host "Registry:   $registry"
    Write-Host "Controller: $controller"
    Write-Host "Importer:   $importer"
    Write-Host "Sender FMU: $senderFmu"
    Write-Host "Receiver:   $receiverFmu"
    Write-Host "Logs:       $($env:LOG_DIR)"

    $started += Start-Logged $registry @("--listen-uri", "silkit://0.0.0.0:$port") (Join-Path $env:LOG_DIR "registry.log")

    $ready = $false
    for ($i = 0; $i -lt 50; $i++) {
        if (Test-PortOpen $port) { $ready = $true; break }
        Start-Sleep -Milliseconds 100
    }
    if (-not $ready) { throw "Registry did not open port $port. See logs\registry.log" }

    $required = @()
    if ($env:SENDER_SYNC -eq "synchronized") { $required += "CounterSender" }
    if ($env:RECEIVER_SYNC -eq "synchronized") { $required += "CounterReceiver" }
    if ($env:EXTRA_RECEIVER -eq "1" -and $env:EXTRA_RECEIVER_SYNC -eq "synchronized") { $required += "CounterReceiver2" }
    if ($required.Count -gt 0) {
        $started += Start-Logged $controller (@("-u", "silkit://localhost:$port", "-l", "info") + $required) (Join-Path $env:LOG_DIR "system-controller.log")
    }
    else {
        Write-Host "No synchronized participants; not starting sil-kit-system-controller."
    }

    function Start-Importer([string]$Participant, [string]$Fmu, [string]$Config, [string]$Sync, [string]$LogName) {
        $args = @(
            "-f", $Fmu,
            "-s", $silkitConfig,
            "-c", $Config,
            "-p", $Participant,
            "--time-sync-mode", $Sync
        )
        return Start-Logged $importer $args (Join-Path $env:LOG_DIR $LogName)
    }

    $sender = Start-Importer "CounterSender" $senderFmu $env:SENDER_CONFIG $env:SENDER_SYNC "sender.log"
    $receiver = Start-Importer "CounterReceiver" $receiverFmu $env:RECEIVER_CONFIG $env:RECEIVER_SYNC "receiver.log"
    $started += $sender
    $started += $receiver
    $receiver2 = $null
    if ($env:EXTRA_RECEIVER -eq "1") {
        $receiver2 = Start-Importer "CounterReceiver2" $receiverFmu $env:EXTRA_RECEIVER_CONFIG $env:EXTRA_RECEIVER_SYNC "receiver2.log"
        $started += $receiver2
    }

    $deadline = (Get-Date).AddSeconds([int]$env:WAIT_SECONDS)
    $watched = @($sender, $receiver)
    if ($receiver2) { $watched += $receiver2 }
    while ((Get-Date) -lt $deadline) {
        $running = @($watched | Where-Object { -not $_.Process.HasExited })
        if ($running.Count -eq 0) { break }
        Start-Sleep -Milliseconds 100
    }

    $failed = $false
    foreach ($job in $watched) {
        if (-not $job.Process.HasExited) {
            Write-Host "Timed out waiting for $($job.LogPath)"
            $failed = $true
            try { $job.Process.Kill() } catch {}
        }
        elseif ($job.Process.ExitCode -ne 0) {
            Write-Host "Importer exit code $($job.Process.ExitCode) ($($job.LogPath))"
            $failed = $true
        }
    }
}
finally {
    foreach ($job in $started) {
        try {
            if (-not $job.Process.HasExited) { $job.Process.Kill() }
            $job.Process.WaitForExit(5000) | Out-Null
            Close-Logged $job
        }
        catch {
            Write-Host "Could not collect $($job.LogPath): $_"
        }
    }
}

Write-Host ""
Write-Host "----- [Sender] lines -----"
Select-String -Path (Join-Path $env:LOG_DIR "sender.log") -Pattern '^\[Sender\]' -ErrorAction SilentlyContinue |
    ForEach-Object { $_.Line }
Write-Host "----- [Receiver] lines -----"
Select-String -Path (Join-Path $env:LOG_DIR "receiver.log") -Pattern '^\[Receiver\]' -ErrorAction SilentlyContinue |
    ForEach-Object { $_.Line }

$senderLines = @(Select-String -Path (Join-Path $env:LOG_DIR "sender.log") -Pattern '^\[Sender\]' -ErrorAction SilentlyContinue)
$receiverLines = @(Select-String -Path (Join-Path $env:LOG_DIR "receiver.log") -Pattern '^\[Receiver\]' -ErrorAction SilentlyContinue)
if ($failed -or $senderLines.Count -eq 0 -or $receiverLines.Count -eq 0) {
    throw "The run did not produce both [Sender] and [Receiver] lines. See $env:LOG_DIR."
}
