# Two FMI 3.0 FMUs exchanging an Int32 over SIL Kit

`CounterSender` and `CounterReceiver` are small Co-Simulation FMUs. Each one is loaded by its own [SIL Kit FMU Importer](https://github.com/vectorgrp/sil-kit-fmu-importer) process. The importer publishes the sender's `out_val` and subscribes the receiver's `in_val` on one SIL Kit topic, `Counter`.

```
CounterSender.fmu                         CounterReceiver.fmu
  out_val (Int32 output)                    in_val (Int32 input)
        |                                         ^
        |  FmuImporter -p CounterSender           |  FmuImporter -p CounterReceiver
        v                                         |
   DataPublisher -- topic "Counter" --> DataSubscriber

        sil-kit-registry  (discovery, default silkit://localhost:8500)
        sil-kit-system-controller CounterSender CounterReceiver
```

The primary target is Windows x64. The same CMake build and the same FMUs run on Linux. Prebuilt FMUs under `prebuilt/` contain both an `x86_64-windows` DLL and an `x86_64-linux` shared library, so you can run before you compile.

## What the FMUs do

`CounterSender` keeps an Int32 counter. It starts at the fixed parameter `start_count` (default 0). Every `fmi3DoStep` adds 1 and stores the result in the output `out_val`. It prints the communication point that `fmi3DoStep` was given:

```text
[Sender] t=0.100 s sent 2
```

`CounterReceiver` has one Int32 input, `in_val`, whose compiled default is 0. Every `fmi3DoStep` prints the value the importer wrote before the step:

```text
[Receiver] t=0.100 s received 1
```

`t` is `currentCommunicationPoint`, the start of that communication interval, in seconds. It is not wall-clock time.

Both FMUs are Co-Simulation with:

| `modelDescription.xml` attribute | Value |
| --- | --- |
| `mightReturnEarlyFromDoStep` | `false` |
| `providesIntermediateUpdate` | `false` |
| `canReturnEarlyAfterIntermediateUpdate` | `false` |
| `hasEventMode` | `false` |

FMI 3 also requires exactly one independent variable. Both FMUs expose `time` (Float64, value reference 0) for that. The importer configs set `IgnoreUnmappedVariables: true`, so `time` is not put on the bus. Only `out_val` and `in_val` are mapped, both to the topic `Counter`.

## Layout

```text
fmus/common/                 FMI 3.0 Co-Simulation glue (fmu3_cs.c)
fmus/CounterSender/          sender.c and modelDescription.xml
fmus/CounterReceiver/        receiver.c and modelDescription.xml
third_party/fmi3/headers/    unmodified FMI 3.0.2 headers (BSD-2-Clause)
config/Config.silkit.yaml    registry URI and a Stdout log sink
config/Sender.importer.yaml
config/Receiver.importer.yaml
config/experiments/          the variations described below
cmake/                       MinGW toolchain and FMU zip helper
scripts/build.sh             Linux build, plus a Windows x64 DLL via mingw-w64
scripts/build.bat            Windows x64 build (Visual Studio -A x64, or MinGW)
scripts/run.sh               registry + both importers + system controller
scripts/run.bat              same on Windows
scripts/fetch-deps.sh        download SIL Kit and the FMU Importer
scripts/fetch-deps.bat       Windows x64 downloads
scripts/validate.py          fmpy validate + standalone simulate
prebuilt/                    FMUs with Windows and Linux binaries
```

`third_party/dist/` and `build/` are local. They are not part of the git checkout. `scripts/fetch-deps` fills `third_party/dist/`.

## Prerequisites

Versions used for the Linux run recorded below:

- [SIL Kit 5.0.8](https://github.com/vectorgrp/sil-kit/releases/tag/v5.0.8) for `sil-kit-registry` and `sil-kit-system-controller`
- [FMU Importer 1.8.1](https://github.com/vectorgrp/sil-kit-fmu-importer/releases/tag/v1.8.1), package `SilKitFmuImporter-1.8.1-xPlatform-x64.zip`
- .NET 10 runtime. The importer is not self-contained. Its runtime config asks for `Microsoft.NETCore.App` 10.0. Install it from <https://dotnet.microsoft.com/download/dotnet/10.0>. Check with `dotnet --list-runtimes`.

The 1.8.1 importer ships its own `libSilKit.so` / `SilKit.dll` and logs `SilKitVersion: 5.0.7` when it creates a participant. The 5.0.8 registry and system controller log `5.0.8`. Those two builds joined the same simulation in the run below. Do not put the importer directory on `LD_LIBRARY_PATH` or `PATH` ahead of the SIL Kit `bin` directory: the utilities would then load the importer's older `libSilKit` instead of their own. `scripts/run.sh` sets `LD_LIBRARY_PATH` only for the importer process.

### Windows

- Windows 10 or 11, 64-bit.
- SIL Kit 5.0.8. Either the per-machine MSI `SilKit-5.0.8.msi` (installs under `SIL Kit`) or the zip `SilKit-5.0.8-Win-x86_64-VS2019.zip`. The tools are `sil-kit-registry.exe` and `sil-kit-system-controller.exe` in the `bin` folder.
- FMU Importer 1.8.1, the xPlatform x64 zip. Use `FmuImporter.exe`. `SilKit.dll` sits next to it; leave it there.
- .NET 10 runtime, as above. A Visual Studio 2026 install that includes .NET 10 also satisfies this.
- To compile: CMake 3.16 or newer, and either Visual Studio 2022 or newer with the Desktop C++ workload, or MinGW-w64 (gcc targeting x86_64). `scripts\build.bat` configures with `cmake -A x64`, and falls back to `cmake/mingw-w64-x86_64.cmake` when that generator is not available.
- Optional, for `scripts/validate.py`: Python 3 and `pip install fmpy`.

### Linux

Tested on Ubuntu 24.04 x64 with gcc 13, CMake 3.28, and the .NET 10.0.15 runtime. `scripts/fetch-deps.sh` picks the Ubuntu 24.04 SIL Kit zip on Ubuntu/Debian 24 and newer, and the Ubuntu 22.04 zip on older releases. You also need `unzip` and `curl`. A Windows cross DLL needs `gcc-mingw-w64-x86-64` (`x86_64-w64-mingw32-gcc`).

## Run the prebuilt FMUs

From the repository root.

Windows (Command Prompt):

```bat
scripts\fetch-deps.bat
scripts\run.bat
```

`fetch-deps.bat` unpacks SIL Kit and the importer under `third_party\dist`, and `run.bat` searches there. If the MSI installed SIL Kit, set `SILKIT_HOME` to that folder (the one that contains `bin\sil-kit-registry.exe`) before `scripts\run.bat`. `dotnet --list-runtimes` must show `Microsoft.NETCore.App` 10.x before `FmuImporter.exe` will start.

Linux:

```bash
./scripts/fetch-deps.sh
export DOTNET_ROOT="$HOME/.dotnet"   # only if you used dotnet-install.sh
export PATH="$DOTNET_ROOT:$PATH"
./scripts/run.sh
```

`run.sh` / `run.bat` look for the tools in `SILKIT_HOME`, `FMU_IMPORTER`, `third_party/dist/`, and then `PATH`. They prefer `build/CounterSender.fmu` when it exists, otherwise `prebuilt/CounterSender.fmu`. `run.bat` stops `sil-kit-registry.exe`, `sil-kit-system-controller.exe`, and `FmuImporter.exe` by image name when it finishes, so do not run it beside another SIL Kit session that uses those same executables.

What the script starts, in order:

1. `sil-kit-registry --listen-uri silkit://0.0.0.0:8500`
2. `sil-kit-system-controller -u silkit://localhost:8500 CounterSender CounterReceiver`
3. `FmuImporter -f CounterSender.fmu -s config/Config.silkit.yaml -c config/Sender.importer.yaml -p CounterSender`
4. The same for the receiver with `-p CounterReceiver`

Only participants started with `--time-sync-mode synchronized` (the default) are passed to the system controller. An unsynchronized importer uses an autonomous lifecycle and never becomes a required participant. Listing it on the system controller waits forever.

The importer YAML sets `StopTime: 1.0`, so both importers exit on their own. The script then stops the registry and the system controller. Logs are written to `logs/sender.log`, `logs/receiver.log`, `logs/registry.log`, and `logs/system-controller.log`.

Override the port with `REGISTRY_PORT` if 8500 is taken. The script rewrites a copy of `Config.silkit.yaml` so the participants use that port. Do not add `ParticipantName` to the shared SIL Kit YAML: that field overrides `-p`, and both importers would try to join under one name.

## Build

Windows, from a Command Prompt in the repository root:

```bat
scripts\build.bat
```

That configures a 64-bit build (`cmake -A x64`, or the x86_64 MinGW toolchain if Visual Studio is not the generator), builds `CounterSender.dll` and `CounterReceiver.dll`, and packs `build\CounterSender.fmu` and `build\CounterReceiver.fmu`. The FMI folder inside the FMU is `binaries/x86_64-windows`. If `prebuilt\` already contains a Linux `.so`, that binary is copied into the new FMU so a Windows rebuild does not drop the Linux half.

Linux, including a MinGW Windows DLL when the cross compiler is installed:

```bash
./scripts/build.sh
```

That writes dual-platform FMUs to `build/` and `prebuilt/`. A plain CMake build without the script produces an FMU for the host only:

```bash
cmake -S . -B build -DCMAKE_BUILD_TYPE=Release
cmake --build build
```

On Linux the host FMU lands in `build/linux/` when you use `scripts/build.sh`'s build directory. Cross-compiling by hand:

```bash
cmake -S . -B build/windows -DCMAKE_TOOLCHAIN_FILE=cmake/mingw-w64-x86_64.cmake -DCMAKE_BUILD_TYPE=Release
cmake --build build/windows
```

The MinGW DLL is linked with `-static-libgcc` and a static winpthread, so its import table is only `KERNEL32.dll` and `msvcrt.dll`. The importer extracts the FMU into a temporary directory and would not find a MinGW runtime DLL sitting somewhere else on the machine.

`modelIdentifier` is `CounterSender` / `CounterReceiver`, which is also the binary name. The importer loads `binaries/x86_64-windows/<modelIdentifier>.dll` or `binaries/x86_64-linux/<modelIdentifier>.so`.

## Where the prints show up

Each step prints with `printf` and `fflush(stdout)`. The FMU is loaded in-process by `FmuImporter`, so that write goes to the importer's standard output. The run script redirects that stream into `logs/sender.log` or `logs/receiver.log`. On a console, you see it in the importer's window.

The same line is passed to the FMI log callback (`logEvents`, status OK). The importer formats it as an `FmuLogger` message and sends it through the SIL Kit logger. `config/Config.silkit.yaml` has a Stdout sink at level Info, so the formatted copy is on the same stream, immediately after the raw line.

On Windows the prebuilt DLL is a MinGW build. A DLL whose C runtime is not the process CRT often has a `stdout` that is not the .NET console. `fmu_printf` still calls `printf`/`fflush`, and if the C runtime's stdout handle is not the process standard-output handle it also `WriteFile`s that handle. The FMI logger path does not depend on the DLL's C runtime. The Windows `WriteFile` path was not executed in this environment; see [What was verified](#what-was-verified).

This is the sender log from the Linux run (SIL Kit 5.0.8 registry, FMU Importer 1.8.1). The raw `printf` line is the one without a timestamp:

```text
[2026-12-01 20:11:15.068] [CounterSender] [info] [User] Starting Simulation.
[2026-12-01 20:11:15.072] [CounterSender] [info] [LifeCycle] Simulation is now running
[Sender] t=0.000 s sent 1
[2026-12-01 20:11:15.083] [CounterSender] [info] [User] FmuLogger: status=OK; category=logEvents;
  message=[Sender] t=0.000 s sent 1
[Sender] t=0.100 s sent 2
[2026-12-01 20:11:15.098] [CounterSender] [info] [User] FmuLogger: status=OK; category=logEvents;
  message=[Sender] t=0.100 s sent 2
...
[Sender] t=0.900 s sent 10
[2026-12-01 20:11:15.101] [CounterSender] [info] [User] FmuLogger: status=OK; category=logEvents;
  message=[Sender] t=0.900 s sent 10
[2026-12-01 20:11:15.102] [CounterSender] [info] [LifeCycle] Simulation is stopping
```

And the receiver, same run:

```text
[2026-12-01 20:11:15.071] [CounterReceiver] [info] [LifeCycle] Simulation is now running
[Receiver] t=0.000 s received 0
[2026-12-01 20:11:15.097] [CounterReceiver] [info] [User] FmuLogger: status=OK; category=logEvents;
  message=[Receiver] t=0.000 s received 0
[Receiver] t=0.100 s received 1
[Receiver] t=0.200 s received 2
[Receiver] t=0.300 s received 3
[Receiver] t=0.400 s received 4
[Receiver] t=0.500 s received 5
[Receiver] t=0.600 s received 6
[Receiver] t=0.700 s received 7
[Receiver] t=0.800 s received 8
[Receiver] t=0.900 s received 9
```

You may also see one Info line saying the registry URI `silkit://127.0.0.1:8500` differs from `silkit://localhost:8500` and that the configured URI is used. That is the importer noticing the registry's resolved address. It is not a failure.

## Timing

`StepSize` in the importer YAML is nanoseconds. The checked-in configs use `100000000` (100 ms) and `StopTime: 1.0` (seconds). That is ten communication steps, at t = 0.000, 0.100, …, 0.900. The stop time is reached at 1.0 s, after the step that started at 0.900 s, and the importer stops the SIL Kit simulation. Because both participants are coordinated, the first one to hit `StopTime` stops the other as well.

In synchronized mode this 100 ms is simulation time. The run above went from "Simulation is now running" at 20:11:15.072 to "Simulation is stopping" at 20:11:15.102, about 30 ms of wall clock for 1.0 s of virtual time. Virtual time runs as fast as both FMUs can step. To see the lines arrive about one per 100 ms of wall clock, start both importers with `--time-sync-mode unsynchronized` (the script's `SENDER_SYNC` and `RECEIVER_SYNC` variables). That mode paces steps to the wall clock and does not use the system controller.

### The receiver is one step behind

At the same communication point the receiver prints the sender's previous value, not the value the sender prints on that line:

| t (s) | Sender prints | Receiver prints |
| --- | --- | --- |
| 0.000 | sent 1 | received 0 |
| 0.100 | sent 2 | received 1 |
| 0.200 | sent 3 | received 2 |
| 0.900 | sent 10 | received 9 |

That lag is what this importer and SIL Kit time synchronization do, and it showed up the same way with a 10 ms step.

The importer's step callback publishes the FMU's current outputs on the first callback and returns without calling `fmi3DoStep`. For the sender those initial outputs are `out_val = start_count` (0 unless you override the parameter). On every later callback it:

1. writes inputs whose SIL Kit timestamp is at or before the previous step (last sample wins),
2. calls `fmi3DoStep`,
3. reads outputs and publishes them.

The `1` printed by the sender at t = 0.000 is published only after that `doStep` returns. The receiver does not apply it until its next step, t = 0.100. At t = 0.000 the receiver still has the initial sample, 0.

Setting `start_count` to 100 confirms which value that first sample is. The sender's first `doStep` prints `sent 101`. The receiver's first line is `received 100`, the initial output, which `doStep` never printed. The following lines are `received 101`, `received 102`, and so on.

## Experiments

Run them from the repository root. Linux examples are shown. In Command Prompt, set the same variables and run `scripts\run.bat`. Those `set` values stay in that window until you change them. Each command replaces `logs/`.

```bat
set SENDER_CONFIG=%CD%\config\experiments\Sender.step-10ms.yaml
set RECEIVER_CONFIG=%CD%\config\experiments\Receiver.step-10ms.yaml
scripts\run.bat
```

### Change the step size

`config/experiments/Sender.step-10ms.yaml` and `Receiver.step-10ms.yaml` use `StepSize: 10000000` (10 ms) and `StopTime: 0.1`.

```bash
SENDER_CONFIG=config/experiments/Sender.step-10ms.yaml \
RECEIVER_CONFIG=config/experiments/Receiver.step-10ms.yaml \
./scripts/run.sh
```

Observed: `[Sender] t=0.000 s sent 1`, then `t=0.010 s sent 2`, through `t=0.090 s sent 10`. The receiver still prints one less at the same `t` (`t=0.000` received 0, `t=0.010` received 1, …). Change both files together. The two participants each request their own step; the printed times line up one-for-one when the steps match.

The step size does not slow synchronized mode down. It changes how much virtual time each `doStep` covers.

### Break the link

`config/experiments/Receiver.wrong-topic.yaml` subscribes to `NotTheCounter`.

```bash
RECEIVER_CONFIG=config/experiments/Receiver.wrong-topic.yaml ./scripts/run.sh
```

Observed: the sender still counts 1…10, and every receiver line is `received 0`. Nothing is published on the topic the receiver subscribed to, so `in_val` stays at its compiled default.

### Run one side unsynchronized

```bash
RECEIVER_SYNC=unsynchronized ./scripts/run.sh
```

The script leaves `CounterReceiver` off the system controller, because an unsynchronized importer is autonomous. Observed: the sender still finishes in one burst (1…10). The receiver steps on the wall clock and prints `received 0` on all ten lines. The sender has published and disconnected before those wall-clock steps, and this pub/sub link does not replay the missed samples.

Run both sides unsynchronized if you want the exchange and the wall-clock pace:

```bash
SENDER_SYNC=unsynchronized RECEIVER_SYNC=unsynchronized ./scripts/run.sh
```

Observed: no system controller is started, the lines are about 100 ms of wall clock apart, and the values are the same one-step lag as the synchronized run (`sent 1` with `received 0`, then `sent 2` with `received 1`, …).

Passing an unsynchronized participant's name to `sil-kit-system-controller` makes the controller wait for a coordinated participant that will never register.

### Change the receiver's start value

The compiled default of `in_val` is 0, matching `start="0"` in `modelDescription.xml`. The FMU does not read the XML at runtime. Editing only that attribute and re-zipping the FMU does not change what the binary does. The importer pushes a new initial value when the YAML lists the variable under `Parameters` (it calls `fmi3SetInt32` during initialization):

```yaml
Parameters:
  - VariableName: in_val
    Value: 42
```

`config/experiments/Receiver.start-value.yaml` does that and still subscribes to `Counter`. Observed: the receiver prints the same 0, 1, 2, … series as the default run. The sender's initial `out_val` of 0 is applied before the first `doStep`, so 42 is overwritten and never printed.

`config/experiments/Receiver.isolated-start.yaml` sets `in_val` to 42 and subscribes to `NotTheCounter`. Observed: every line is `received 42`.

The sender's `start_count` is a real FMI parameter, so the same mechanism changes the counter without a rebuild:

```bash
SENDER_CONFIG=config/experiments/Sender.start-count.yaml ./scripts/run.sh
```

Observed: sender prints `sent 101` … `sent 110`. Receiver prints `received 100` at t = 0.000, then `received 101` at t = 0.100, through `received 109`.

### Transformation Factor and Offset

`config/experiments/Receiver.transform.yaml` sets `Factor: 10` and `Offset: 1` on `in_val`. The importer applies `factor * raw + offset` to an input after it is received, then casts back to Int32.

```bash
RECEIVER_CONFIG=config/experiments/Receiver.transform.yaml ./scripts/run.sh
```

Observed:

```text
[Receiver] t=0.000 s received 1
[Receiver] t=0.100 s received 11
[Receiver] t=0.200 s received 21
...
[Receiver] t=0.900 s received 91
```

`1` is `10 * 0 + 1` (the sender's initial output). `11` is `10 * 1 + 1` (the value the sender printed at t = 0.000). `21` is `10 * 2 + 1`. The one-step lag is still there; the transform is applied to the lagged sample.

### Add a second receiver

```bash
EXTRA_RECEIVER=1 ./scripts/run.sh
```

This starts a third importer as `-p CounterReceiver2` with the same receiver FMU and config, and adds `CounterReceiver2` to the system controller. Observed: `logs/receiver.log` and `logs/receiver2.log` print the same series (`received 0` at t = 0.000, then 1, 2, …). Both FMUs use the text `[Receiver]`. The SIL Kit lines in each log carry the participant name (`CounterReceiver` or `CounterReceiver2`), which is how you tell the processes apart.

A late subscriber is not in the required-participant list, so virtual time can start without it and it will miss samples. Keep the extra receiver on the system controller, which the script does.

## Standalone check with fmpy

```bash
python3 -m pip install fmpy
python3 scripts/validate.py
```

`validate.py` checks both FMUs with `fmpy.validation.validate_fmu`, checks the three Co-Simulation flags above, simulates the sender, and simulates the receiver with an input trajectory of 5 and then 9.

With fmpy 0.3.32 on the Linux binaries, validation reported no problems. The sender's `out_val` was 0 at t = 0 (the initial value) and then 1, 2, 3, 4, 5 at t = 0.1 … 0.5. The receiver printed `received 5` at t = 0.000 and t = 0.100, then `received 9` at t = 0.200. That simulation does not involve SIL Kit, so there is no one-step transport lag; fmpy writes the input before `doStep`.

## What was verified

On Ubuntu 24.04 x64, with SIL Kit 5.0.8 (`sil-kit-registry` and `sil-kit-system-controller`) and FMU Importer 1.8.1 against the .NET 10.0.15 runtime:

- `scripts/build.sh` produced `CounterSender.fmu` and `CounterReceiver.fmu` containing `binaries/x86_64-linux/*.so` and `binaries/x86_64-windows/*.dll`.
- `x86_64-w64-mingw32-objdump -p` on `CounterSender.dll` shows imports of `KERNEL32.dll` and `msvcrt.dll` only. `nm -D` on the `.so` shows `fmi3InstantiateCoSimulation`, `fmi3DoStep`, and `fmi3GetInt32`.
- `scripts/validate.py` passed for both prebuilt FMUs (fmpy 0.3.32).
- `scripts/run.sh` ran the full chain. The sender printed `sent 1` … `sent 10`. The receiver printed `received 0` … `received 9`. The system controller logged SIL Kit 5.0.8 and shut down when a participant hit `StopTime`. The importer logged `SilKitVersion: 5.0.7` from the library in its own package.
- The experiments in the previous section were run the same way: 10 ms steps, a broken topic, `start_count` 100, receiver start 42 with and without the topic connected, Factor/Offset, one side unsynchronized, both sides unsynchronized, and a second receiver.

Not verified here:

- The Windows DLL was not loaded on Windows, and `scripts\build.bat`, `scripts\run.bat`, and `scripts\fetch-deps.bat` were not executed there. The DLL was cross-compiled with x86_64 mingw-w64 on Ubuntu. An MSVC x64 build of the same sources was not run.
- The `WriteFile` fallback that covers a MinGW DLL whose `stdout` is not the .NET console was not exercised. On Linux, `printf`/`fflush` and the FMI logger both showed up on the importer's stdout, which is the log excerpt above.
- `scripts/fetch-deps.sh` was checked for its "already downloaded" path. The zip checksums in that script match the GitHub release assets for SIL Kit 5.0.8 (Ubuntu 22.04 and 24.04) and FMU Importer 1.8.1 xPlatform x64; the Windows zip checksum matches the 5.0.8 Win64 VS2019 asset.

## License

The example code is MIT, see `LICENSE`. The files in `third_party/fmi3/headers/` are the FMI 3.0.2 headers from the Modelica Association Project "FMI" and stay under the BSD-2-Clause license printed in each header.
