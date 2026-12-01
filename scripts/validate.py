#!/usr/bin/env python3
"""Validate both FMUs with fmpy and simulate them without SIL Kit.

Usage:
    python3 scripts/validate.py
    python3 scripts/validate.py prebuilt/CounterSender.fmu prebuilt/CounterReceiver.fmu

Requires the fmpy package (pip install fmpy).
"""

from __future__ import annotations

import os
import sys
import tempfile
from pathlib import Path


def capture_stdout(fn):
    """Capture the process stdout fd, including printf from an in-process FMU."""
    saved = os.dup(1)
    fd, name = tempfile.mkstemp(prefix="fmu-stdout-")
    try:
        os.dup2(fd, 1)
        try:
            fn()
        finally:
            sys.stdout.flush()
            os.dup2(saved, 1)
    finally:
        os.close(saved)
        os.close(fd)
    text = Path(name).read_text(encoding="utf-8", errors="replace")
    os.remove(name)
    return text


def lines_with(text: str, prefix: str) -> list[str]:
    return [line for line in text.splitlines() if line.startswith(prefix)]


def main() -> int:
    try:
        from fmpy import read_model_description, simulate_fmu
        from fmpy.validation import validate_fmu
    except ImportError:
        print("fmpy is not installed. pip install fmpy", file=sys.stderr)
        return 2

    root = Path(__file__).resolve().parents[1]
    if len(sys.argv) > 1:
        fmus = [Path(arg) for arg in sys.argv[1:]]
    else:
        fmus = [
            root / "prebuilt" / "CounterSender.fmu",
            root / "prebuilt" / "CounterReceiver.fmu",
        ]

    failures = 0
    for fmu in fmus:
        print(f"== {fmu}")
        if not fmu.is_file():
            print(f"  missing: {fmu}", file=sys.stderr)
            failures += 1
            continue
        problems = validate_fmu(str(fmu))
        if problems:
            print("  validation problems:")
            for problem in problems:
                print(f"    {problem}")
            failures += 1
        else:
            print("  validation: ok")

        md = read_model_description(str(fmu))
        cosim = md.coSimulation
        for attr, expected in (
            ("providesIntermediateUpdate", False),
            ("mightReturnEarlyFromDoStep", False),
            ("canReturnEarlyAfterIntermediateUpdate", False),
        ):
            actual = getattr(cosim, attr)
            if actual is not False:
                print(f"  {attr} is {actual}, expected False")
                failures += 1

        if md.modelName == "CounterSender":
            failures += check_sender(fmu, simulate_fmu)
        elif md.modelName == "CounterReceiver":
            failures += check_receiver(fmu, simulate_fmu)
        else:
            print(f"  simulated without model-specific checks ({md.modelName})")
            simulate_fmu(str(fmu), stop_time=0.3, output_interval=0.1)

    if failures:
        print(f"{failures} check(s) failed", file=sys.stderr)
        return 1
    print("all checks passed")
    return 0


def check_sender(fmu: Path, simulate_fmu) -> int:
    def run():
        result = simulate_fmu(
            str(fmu),
            stop_time=0.5,
            output_interval=0.1,
            output=["out_val"],
        )
        text_holder.append(result)

    text_holder: list = []
    printed = capture_stdout(run)
    result = text_holder[0]
    print("  time     out_val")
    for row in result:
        print(f"  {row['time']:.3f}    {int(row['out_val'])}")

    values = [int(row["out_val"]) for row in result]
    times = [float(row["time"]) for row in result]
    # fmpy records the initial value at t=0, then one sample per step.
    if not values or values[0] != 0:
        print(f"  expected out_val 0 at the first sample, got {values[:4]}")
        return 1
    for index in range(1, len(values)):
        expected = index
        if abs(times[index] - 0.1 * index) > 1e-9 or values[index] != expected:
            print(f"  expected t={0.1 * index:.3f} out_val={expected}, got t={times[index]} value={values[index]}")
            return 1
    sent = lines_with(printed, "[Sender]")
    print(f"  printf lines: {len(sent)}")
    for line in sent:
        print(f"    {line}")
    if [line for line in sent if "sent 1" in line] == []:
        print("  sender printf did not report 'sent 1'")
        return 1
    return 0


def check_receiver(fmu: Path, simulate_fmu) -> int:
    import numpy as np

    trajectory = np.array(
        [(0.0, 5), (0.2, 9)],
        dtype=[("time", np.float64), ("in_val", np.int32)],
    )

    def run():
        simulate_fmu(
            str(fmu),
            stop_time=0.3,
            output_interval=0.1,
            input=trajectory,
        )

    printed = capture_stdout(run)
    received = lines_with(printed, "[Receiver]")
    print(f"  printf lines: {len(received)}")
    for line in received:
        print(f"    {line}")
    if not any("received 5" in line for line in received):
        print("  receiver printf did not report the input value 5")
        return 1
    if not any("received 9" in line for line in received):
        print("  receiver printf did not report the input value 9")
        return 1
    return 0


if __name__ == "__main__":
    sys.exit(main())
