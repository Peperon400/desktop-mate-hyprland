#!/usr/bin/env python3
"""Ajusta únicamente la ventana flotante de Desktop Mate a su silueta estable."""

import fcntl
import json
import os
from pathlib import Path
import re
import socket
from time import monotonic, sleep

WIDTHS = (360, 460, 600, 720)
HEIGHTS = (420, 520, 660, 780)
INTERVAL = 0.9


def hypr(command):
    if not isinstance(command, str):
        raise TypeError("El comando IPC debe ser texto")
    socket_path = Path(os.environ["XDG_RUNTIME_DIR"]) / "hypr" / os.environ["HYPRLAND_INSTANCE_SIGNATURE"] / ".socket.sock"
    with socket.socket(socket.AF_UNIX) as connection:
        connection.settimeout(1.0)
        connection.connect(str(socket_path))
        connection.sendall(command.encode())
        with connection.makefile("rb") as response:
            result = response.read(1_000_000)
    if command.startswith("j/"):
        return json.loads(result)
    return result.decode().strip()


def proposed_size(low, high, current, sizes):
    span = high - low
    required = max(span + 80, current - low + 24)
    if low <= 12 and span < current * 0.65:
        # A small avatar parked against an edge is probably moving, not clipped.
        return current
    if span >= current * 0.76:
        required = max(required, current + 1)

    size = next((option for option in sizes if option >= required), sizes[-1])
    if size < current and required > size - 24:
        return current
    return size


def target_size(box, mask):
    _, _, width, height = box
    left, top, right, bottom, rendered_width, rendered_height = mask
    if min(width, height, rendered_width, rendered_height) <= 0:
        return width, height
    return (
        proposed_size(left * width / rendered_width, right * width / rendered_width, width, WIDTHS),
        proposed_size(top * height / rendered_height, bottom * height / rendered_height, height, HEIGHTS),
    )


def usable_box(box, size, monitor):
    x, y, width, height = box
    new_width, new_height = size
    scale = monitor["scale"]
    display_width, display_height = monitor["width"], monitor["height"]
    if monitor.get("transform", 0) % 2:
        display_width, display_height = display_height, display_width
    new_width = min(new_width, int(display_width / scale) - 48)
    new_height = min(new_height, int(display_height / scale) - 72)
    return [
        max(monitor["x"] + 16, x + width - new_width),
        max(monitor["y"] + 16, y + height - new_height),
        new_width,
        new_height,
    ]


def apply_box(address, box):
    if not re.fullmatch(r"0x[0-9a-fA-F]+", address):
        raise ValueError("Identificador de ventana no válido")
    x, y, width, height = map(int, box)
    window = f'"address:{address}"'
    return hypr(
        f'/eval hl.dispatch(hl.dsp.window.resize({{window={window},x={width},y={height},relative=false}})); '
        f'hl.dispatch(hl.dsp.window.move({{window={window},x={x},y={y},relative=false}}))'
    )


def span_area(mask):
    return (mask[2] - mask[0]) * (mask[3] - mask[1]) / (mask[4] * mask[5])


def in_use(window):
    if hypr("j/activewindow").get("address") == window["address"]:
        return True
    mouse = hypr("j/cursorpos")
    x, y, width, height = window["box"]
    return x <= mouse["x"] < x + width and y <= mouse["y"] < y + height


def run():
    address = None
    startup_deadline = monotonic() + 50
    proposal, repetitions = None, 0
    pending = None
    allow_change_after = 0
    while True:
        now = monotonic()
        window = hypr("j/desktop-mate-region")
        if not window:
            if address is not None or now > startup_deadline:
                return
            sleep(INTERVAL)
            continue

        if address != window["address"]:
            address = window["address"]
            pending, proposal, repetitions = None, None, 0
        box, mask = window["box"], window["mask"]

        if pending and now >= pending[0]:
            _, previous, expected, old_area = pending
            pending = None
            # Revert an unsuccessful resize once, then leave Unity alone for
            # the rest of this launch.
            resized = all(abs(a - b) <= 12 for a, b in zip(box[2:], expected[2:]))
            if not resized or not mask or span_area(mask) * box[2] * box[3] < old_area * 0.55:
                if box != previous:
                    apply_box(address, previous)
                print("Desktop Mate no conservó la silueta al redimensionarse. Restaurado el tamaño anterior.")
                return

        if not pending and mask and now >= allow_change_after and not in_use(window):
            wanted = target_size(box, mask)
            if wanted == tuple(box[2:]):
                proposal, repetitions = None, 0
            elif wanted == proposal:
                repetitions += 1
            else:
                proposal, repetitions = wanted, 1

            if repetitions >= 3:
                monitor = next((m for m in hypr("j/monitors") if m["id"] == window["monitor"]), None)
                if monitor:
                    next_box = usable_box(box, wanted, monitor)
                    if next_box != box:
                        apply_box(address, next_box)
                        pending = (now + 3.2, box, next_box, span_area(mask) * box[2] * box[3])
                        allow_change_after = now + 5.5
                        print(f"Ventana de Desktop Mate ajustada a {next_box[2]} × {next_box[3]}.")
                proposal, repetitions = None, 0
        elif not pending:
            proposal, repetitions = None, 0

        sleep(INTERVAL)


if __name__ == "__main__":
    try:
        runtime = Path(os.environ["XDG_RUNTIME_DIR"])
        signature = os.environ["HYPRLAND_INSTANCE_SIGNATURE"]
        with (runtime / f"desktop-mate-adaptable-{signature}.lock").open("a") as lock:
            fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
            run()
    except BlockingIOError:
        pass
    except (OSError, KeyError, ValueError) as error:
        print(f"Ajuste de tamaño detenido: {error}")
