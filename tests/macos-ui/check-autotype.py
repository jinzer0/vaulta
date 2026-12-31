"""Validate two synthetic Auto-Type receiver traces without reading typed text."""

import argparse
import csv
from pathlib import Path
from typing import NamedTuple

SECOND = 1_000_000_000
MAX_HEARTBEAT_GAP = SECOND
MAX_STATUS_GAP = 2 * SECOND
MAX_PRELOCK_INPUT_GAP = SECOND
SCREEN_EVENTS = {"screen-locked", "screen-unlocked"}
STATUS_EVENTS = {"vault-open", "vault-locked", "status-error"}


class Event(NamedTuple):
    time: int
    name: str
    window: str
    count: int


def read_trace(path):
    with path.open(newline="", encoding="ascii") as stream:
        rows = csv.reader(stream, delimiter="\t")
        if next(rows, None) != ["uptime_ns", "event", "window", "count"]:
            raise ValueError("Invalid receiver trace header")
        events = []
        for row in rows:
            if len(row) != 4 or not row[0].isdigit() or not row[3].isdigit():
                raise ValueError("Invalid receiver trace row")
            time, name, window, count = int(row[0]), row[1], row[2], int(row[3])
            if name == "input":
                valid = window in {"A", "B"} and count > 0
            elif name == "interference":
                valid = window in {"A", "B"} and count == 0
            elif name == "focus":
                valid = window in {"A", "B", "-"} and count == 0
            else:
                valid = name in SCREEN_EVENTS | STATUS_EVENTS | {"heartbeat"} and window == "-" and count == 0
            if not valid:
                raise ValueError("Invalid receiver trace event")
            if events and time < events[-1].time:
                raise ValueError("Receiver trace must be monotonic")
            events.append(Event(time, name, window, count))
        return events


def intended_input(events, target):
    focus = "-"
    inputs = []
    for event in events:
        if event.name == "focus":
            focus = event.window
        elif event.name == "input":
            if event.window != target or focus != target:
                raise ValueError("Input reached an unfocused or unintended window")
            inputs.append(event)
        elif event.name == "interference":
            raise ValueError("Unexpected input interfered with the trial")
    return inputs


def baseline_duration(events, target, expected):
    if any(event.name in SCREEN_EVENTS for event in events):
        raise ValueError("Baseline must run without screen lock")
    inputs = intended_input(events, target)
    if not inputs or sum(event.count for event in inputs) != expected:
        raise ValueError("Baseline did not deliver the complete synthetic sequence")
    duration = inputs[-1].time - inputs[0].time
    if duration <= 0:
        raise ValueError("Baseline did not measure an input interval")
    return duration


def replay_window(events, target):
    saw_locked_vault = False
    last_open = None
    focus = "-"
    start = previous = None
    longest = 0
    for time, name, window, _ in events:
        if last_open is not None and time - last_open > MAX_STATUS_GAP:
            last_open = None
            start = previous = None
        if name == "focus":
            focus = window
        elif name in STATUS_EVENTS:
            saw_locked_vault |= name == "vault-locked"
            last_open = time if saw_locked_vault and name == "vault-open" else None

        if last_open is None or focus != target:
            start = previous = None
        elif name == "heartbeat":
            if previous is None or time - previous > MAX_HEARTBEAT_GAP:
                start = time
            previous = time
            longest = max(longest, time - start)
    return saw_locked_vault, longest


def verify(baseline, trial, target, expected):
    duration = baseline_duration(baseline, target, expected)
    boundaries = [(i, event.name) for i, event in enumerate(trial) if event.name in SCREEN_EVENTS]
    if [name for _, name in boundaries] != ["screen-locked", "screen-unlocked"]:
        raise ValueError("Expected one macOS screen lock followed by one unlock")
    locked_at, unlocked_at = (index for index, _ in boundaries)
    before_lock, after_lock = trial[:locked_at], trial[locked_at + 1:]
    lock_time = trial[locked_at].time
    status = [event for event in before_lock if event.name in STATUS_EVENTS]
    if (not status or status[-1].name != "vault-open"
            or lock_time - status[-1].time > MAX_STATUS_GAP):
        raise ValueError("Expected a recent open vault observation before the screen lock")
    inputs = intended_input(before_lock, target)
    prefix = sum(event.count for event in inputs)
    if not 0 < prefix < expected:
        raise ValueError("Expected partial input before the screen lock")
    if lock_time - inputs[-1].time > MAX_PRELOCK_INPUT_GAP:
        raise ValueError("Input stopped too early to attribute it to the screen lock")
    final_focus = [event.window for event in before_lock[before_lock.index(inputs[-1]) + 1:]
                   if event.name == "focus"]
    if final_focus not in ([], ["-"]):
        raise ValueError("Focus changed to another window or returned before the screen lock")
    if any(event.name in {"input", "interference"} for event in after_lock):
        raise ValueError("Input or interference was recorded after the screen lock")
    saw_locked_vault, observed = replay_window(trial[unlocked_at + 1:], target)
    if not saw_locked_vault:
        raise ValueError("No locked vault was observed after the screen unlocked")
    if observed < duration:
        raise ValueError("Insufficient continuous observation after reopening the vault")
    return prefix, observed


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("baseline", type=Path)
    parser.add_argument("trial", type=Path)
    parser.add_argument("target", choices=["A", "B"])
    parser.add_argument("expected_count", type=int)
    args = parser.parse_args()
    if args.expected_count < 2:
        parser.error("expected_count must be at least 2")
    try:
        prefix, observed = verify(
            read_trace(args.baseline), read_trace(args.trial), args.target, args.expected_count,
        )
    except (OSError, UnicodeError, csv.Error):
        parser.exit(1, "Cannot read receiver traces\n")
    except ValueError as error:
        parser.exit(1, f"Receiver evidence failed: {error}\n")
    print(f"PASS: {prefix}/{args.expected_count} characters before lock, "
          f"zero after lock, {observed / SECOND:.3f} seconds with focus after reopening")


if __name__ == "__main__":
    main()
