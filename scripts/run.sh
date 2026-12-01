#!/usr/bin/env bash
# Start sil-kit-registry, both FMU Importer participants, and
# sil-kit-system-controller. The importer configs supply StopTime, so the
# importers exit on their own. Logs land in logs/.

set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT"

SENDER_CONFIG="${SENDER_CONFIG:-$ROOT/config/Sender.importer.yaml}"
RECEIVER_CONFIG="${RECEIVER_CONFIG:-$ROOT/config/Receiver.importer.yaml}"
SENDER_SYNC="${SENDER_SYNC:-synchronized}"
RECEIVER_SYNC="${RECEIVER_SYNC:-synchronized}"
EXTRA_RECEIVER="${EXTRA_RECEIVER:-0}"
EXTRA_RECEIVER_CONFIG="${EXTRA_RECEIVER_CONFIG:-$RECEIVER_CONFIG}"
EXTRA_RECEIVER_SYNC="${EXTRA_RECEIVER_SYNC:-$RECEIVER_SYNC}"
REGISTRY_PORT="${REGISTRY_PORT:-8500}"
LOG_DIR="${LOG_DIR:-$ROOT/logs}"
WAIT_SECONDS="${WAIT_SECONDS:-45}"

if [[ -d "${HOME}/.dotnet" ]]; then
  export DOTNET_ROOT="${DOTNET_ROOT:-$HOME/.dotnet}"
  export PATH="$DOTNET_ROOT:$PATH"
fi

pick_fmu() {
  local name="$1"
  local override="${2:-}"
  local candidate
  if [[ -n "$override" ]]; then
    echo "$override"
    return
  fi
  for candidate in \
    "$ROOT/build/${name}.fmu" \
    "$ROOT/build/linux/${name}.fmu" \
    "$ROOT/build/Release/${name}.fmu" \
    "$ROOT/prebuilt/${name}.fmu"
  do
    if [[ -f "$candidate" ]]; then
      echo "$candidate"
      return
    fi
  done
  echo "error: ${name}.fmu not found. Build it with scripts/build.sh or use prebuilt/." >&2
  exit 1
}

find_tool() {
  local filename="$1"
  shift
  local candidate found
  for candidate in "$@"; do
    [[ -z "$candidate" ]] && continue
    # A directory is "executable" on Unix, so test -f before -d.
    if [[ -f "$candidate" && -x "$candidate" ]]; then
      echo "$candidate"
      return 0
    fi
    if [[ -d "$candidate" ]]; then
      found="$(find "$candidate" -type f -name "$filename" -print -quit 2>/dev/null || true)"
      if [[ -n "$found" && -x "$found" ]]; then
        echo "$found"
        return 0
      fi
    fi
  done
  if command -v "$filename" >/dev/null 2>&1; then
    command -v "$filename"
    return 0
  fi
  return 1
}

SENDER_FMU="$(pick_fmu CounterSender "${SENDER_FMU:-}")"
RECEIVER_FMU="$(pick_fmu CounterReceiver "${RECEIVER_FMU:-}")"

registry_args=("$ROOT/third_party/dist/sil-kit")
controller_args=("$ROOT/third_party/dist/sil-kit")
importer_args=("$ROOT/third_party/dist/fmu-importer")
if [[ -n "${SILKIT_REGISTRY:-}" ]]; then
  registry_args=("${SILKIT_REGISTRY}" "${registry_args[@]}")
fi
if [[ -n "${SILKIT_SYSTEM_CONTROLLER:-}" ]]; then
  controller_args=("${SILKIT_SYSTEM_CONTROLLER}" "${controller_args[@]}")
fi
if [[ -n "${SILKIT_HOME:-}" ]]; then
  registry_args=("$SILKIT_HOME/bin/sil-kit-registry" "$SILKIT_HOME" "${registry_args[@]}")
  controller_args=("$SILKIT_HOME/bin/sil-kit-system-controller" "$SILKIT_HOME" "${controller_args[@]}")
fi
if [[ -n "${FMU_IMPORTER:-}" ]]; then
  importer_args=("${FMU_IMPORTER}" "${importer_args[@]}")
fi
if [[ -n "${FMU_IMPORTER_HOME:-}" ]]; then
  importer_args=("$FMU_IMPORTER_HOME/FmuImporter" "$FMU_IMPORTER_HOME" "${importer_args[@]}")
fi

REGISTRY="$(find_tool sil-kit-registry "${registry_args[@]}" || true)"
CONTROLLER="$(find_tool sil-kit-system-controller "${controller_args[@]}" || true)"
IMPORTER="$(find_tool FmuImporter "${importer_args[@]}" || true)"

if [[ -z "$REGISTRY" || -z "$CONTROLLER" || -z "$IMPORTER" ]]; then
  echo "Could not find SIL Kit or the FMU Importer." >&2
  echo "  registry:  ${REGISTRY:-missing}" >&2
  echo "  controller:${CONTROLLER:-missing}" >&2
  echo "  importer:  ${IMPORTER:-missing}" >&2
  echo "Run scripts/fetch-deps.sh, or set SILKIT_HOME and FMU_IMPORTER." >&2
  exit 1
fi

mkdir -p "$LOG_DIR"
rm -f "$LOG_DIR"/*.log "$LOG_DIR"/Config.silkit.yaml

if command -v ss >/dev/null 2>&1 && ss -ltn | awk '{print $4}' | grep -q ":${REGISTRY_PORT}$"; then
  echo "Port ${REGISTRY_PORT} is already in use. Set REGISTRY_PORT to a free port." >&2
  exit 1
fi

sed "s#silkit://localhost:8500#silkit://localhost:${REGISTRY_PORT}#g" \
  "$ROOT/config/Config.silkit.yaml" > "$LOG_DIR/Config.silkit.yaml"

# The importer loads libSilKit.so from its own directory. Keep that path off
# the registry and the system controller, which ship their own libSilKit.so.
IMPORTER_LIB_DIR="$(dirname "$IMPORTER")"

pids=()
cleanup() {
  local pid
  for pid in "${pids[@]+"${pids[@]}"}"; do
    if kill -0 "$pid" 2>/dev/null; then
      kill "$pid" 2>/dev/null || true
      wait "$pid" 2>/dev/null || true
    fi
  done
}
trap cleanup EXIT

echo "Registry:   $REGISTRY"
echo "Controller: $CONTROLLER"
echo "Importer:   $IMPORTER"
echo "Sender FMU: $SENDER_FMU"
echo "Receiver:   $RECEIVER_FMU"
echo "Logs:       $LOG_DIR"
"$REGISTRY" --version > "$LOG_DIR/versions.txt" 2>&1 || true
"$IMPORTER" --version >> "$LOG_DIR/versions.txt" 2>&1 || true

"$REGISTRY" --listen-uri "silkit://0.0.0.0:${REGISTRY_PORT}" \
  > "$LOG_DIR/registry.log" 2>&1 &
pids+=("$!")

ready=0
for _ in $(seq 1 50); do
  if (echo >/dev/tcp/127.0.0.1/"${REGISTRY_PORT}") >/dev/null 2>&1; then
    ready=1
    break
  fi
  sleep 0.1
done
if [[ "$ready" -ne 1 ]]; then
  echo "Registry did not open port ${REGISTRY_PORT}. See $LOG_DIR/registry.log" >&2
  exit 1
fi

required=()
if [[ "$SENDER_SYNC" == "synchronized" ]]; then
  required+=(CounterSender)
fi
if [[ "$RECEIVER_SYNC" == "synchronized" ]]; then
  required+=(CounterReceiver)
fi
if [[ "$EXTRA_RECEIVER" == "1" && "$EXTRA_RECEIVER_SYNC" == "synchronized" ]]; then
  required+=(CounterReceiver2)
fi

if [[ ${#required[@]} -gt 0 ]]; then
  "$CONTROLLER" -u "silkit://localhost:${REGISTRY_PORT}" -l info \
    "${required[@]}" > "$LOG_DIR/system-controller.log" 2>&1 &
  pids+=("$!")
else
  echo "No synchronized participants; not starting sil-kit-system-controller."
fi

# Call this directly. Do not wrap it in $(...), or the importer is started in
# a subshell and dies when that subshell returns.
launch_importer() {
  local participant="$1"
  local fmu="$2"
  local config="$3"
  local sync="$4"
  local log="$5"
  LD_LIBRARY_PATH="${IMPORTER_LIB_DIR}${LD_LIBRARY_PATH:+:$LD_LIBRARY_PATH}" \
    "$IMPORTER" \
    -f "$fmu" \
    -s "$LOG_DIR/Config.silkit.yaml" \
    -c "$config" \
    -p "$participant" \
    --time-sync-mode "$sync" \
    > "$log" 2>&1 &
  LAST_PID=$!
  pids+=("$LAST_PID")
}

launch_importer CounterSender "$SENDER_FMU" "$SENDER_CONFIG" "$SENDER_SYNC" "$LOG_DIR/sender.log"
sender_pid=$LAST_PID
launch_importer CounterReceiver "$RECEIVER_FMU" "$RECEIVER_CONFIG" "$RECEIVER_SYNC" "$LOG_DIR/receiver.log"
receiver_pid=$LAST_PID
receiver2_pid=""
if [[ "$EXTRA_RECEIVER" == "1" ]]; then
  launch_importer CounterReceiver2 "$RECEIVER_FMU" "$EXTRA_RECEIVER_CONFIG" "$EXTRA_RECEIVER_SYNC" "$LOG_DIR/receiver2.log"
  receiver2_pid=$LAST_PID
fi

wait_for_exit() {
  local pid="$1"
  local tenths=$((WAIT_SECONDS * 10))
  local i
  for ((i = 0; i < tenths; i++)); do
    if ! kill -0 "$pid" 2>/dev/null; then
      wait "$pid"
      return $?
    fi
    sleep 0.1
  done
  return 124
}

fail=0
if ! wait_for_exit "$sender_pid"; then
  echo "CounterSender importer failed or timed out (exit $?)." >&2
  fail=1
fi
if ! wait_for_exit "$receiver_pid"; then
  echo "CounterReceiver importer failed or timed out (exit $?)." >&2
  fail=1
fi
if [[ -n "$receiver2_pid" ]]; then
  if ! wait_for_exit "$receiver2_pid"; then
    echo "CounterReceiver2 importer failed or timed out (exit $?)." >&2
    fail=1
  fi
fi

echo
echo "----- [Sender] lines -----"
grep -E '^\[Sender\]' "$LOG_DIR/sender.log" || true
echo "----- [Receiver] lines -----"
grep -E '^\[Receiver\]' "$LOG_DIR/receiver.log" || true
if [[ -f "$LOG_DIR/receiver2.log" ]]; then
  echo "----- [Receiver] lines (second process) -----"
  grep -E '^\[Receiver\]' "$LOG_DIR/receiver2.log" || true
fi

if [[ "$fail" -ne 0 ]]; then
  echo >&2
  echo "Importer logs:" >&2
  echo "----- sender -----" >&2
  tail -n 40 "$LOG_DIR/sender.log" >&2 || true
  echo "----- receiver -----" >&2
  tail -n 40 "$LOG_DIR/receiver.log" >&2 || true
  exit 1
fi

if ! grep -q '^\[Sender\]' "$LOG_DIR/sender.log" || ! grep -q '^\[Receiver\]' "$LOG_DIR/receiver.log"; then
  echo "The importers exited, but the expected printf lines are missing." >&2
  echo "Look in $LOG_DIR for the SIL Kit log and any FmuLogger lines." >&2
  exit 1
fi
