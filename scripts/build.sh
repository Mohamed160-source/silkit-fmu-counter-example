#!/usr/bin/env bash
# Build CounterSender.fmu and CounterReceiver.fmu.
# On Linux, also cross-compile the Windows DLLs when mingw-w64 is installed
# and write dual-platform FMUs to prebuilt/ and build/.

set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT"

cmake -S "$ROOT" -B "$ROOT/build/linux" -DCMAKE_BUILD_TYPE=Release
cmake --build "$ROOT/build/linux" --parallel

if command -v x86_64-w64-mingw32-gcc >/dev/null 2>&1; then
  cmake -S "$ROOT" -B "$ROOT/build/windows" \
    -DCMAKE_TOOLCHAIN_FILE="$ROOT/cmake/mingw-w64-x86_64.cmake" \
    -DCMAKE_BUILD_TYPE=Release
  cmake --build "$ROOT/build/windows" --parallel
else
  echo "x86_64-w64-mingw32-gcc not found; building the Linux FMUs only."
fi

package_one() {
  local name="$1"
  local model="$2"
  local linux_lib="$ROOT/build/linux/${name}.so"
  local windows_lib="$ROOT/build/windows/${name}.dll"
  local args=(
    -DNAME="$name"
    -DXML="$ROOT/fmus/${name}/modelDescription.xml"
    -DSTAGING="$ROOT/build/staging-merge/${name}"
    -DSOURCE_DIR="$ROOT"
    -DMODEL_SOURCE="$ROOT/${model}"
  )
  if [[ -f "$linux_lib" ]]; then
    args+=(-DLIB_LINUX="$linux_lib")
  fi
  if [[ -f "$windows_lib" ]]; then
    args+=(-DLIB_WINDOWS="$windows_lib")
  fi
  cmake "${args[@]}" -DOUT="$ROOT/build/${name}.fmu" -P "$ROOT/cmake/package_fmu.cmake"
  cmake "${args[@]}" -DOUT="$ROOT/prebuilt/${name}.fmu" -P "$ROOT/cmake/package_fmu.cmake"
}

package_one CounterSender fmus/CounterSender/sender.c
package_one CounterReceiver fmus/CounterReceiver/receiver.c

echo
echo "Linux exports:"
nm -D "$ROOT/build/linux/CounterSender.so" | grep -E ' fmi3(DoStep|GetInt32|InstantiateCoSimulation)$' || true

if [[ -f "$ROOT/build/windows/CounterSender.dll" ]]; then
  echo
  echo "Windows DLL imports (CounterSender.dll):"
  x86_64-w64-mingw32-objdump -p "$ROOT/build/windows/CounterSender.dll" | grep 'DLL Name'
  if x86_64-w64-mingw32-objdump -p "$ROOT/build/windows/CounterSender.dll" | grep -Eiq 'libgcc|libwinpthread|libstdc\+\+'; then
    echo "error: the Windows DLL still depends on a MinGW runtime DLL." >&2
    echo "The FMU Importer extracts the FMU alone and would fail to load it." >&2
    exit 1
  fi
fi

echo
echo "FMUs:"
ls -l "$ROOT/build/"*.fmu "$ROOT/prebuilt/"*.fmu
