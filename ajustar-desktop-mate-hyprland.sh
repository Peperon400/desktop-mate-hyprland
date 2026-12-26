#!/usr/bin/env bash
set -euo pipefail

hypr_dir=${XDG_CONFIG_HOME:-$HOME/.config}/hypr
config="$hypr_dir/hyprland.lua"
if [[ ! -f "$config" || ! -w "$hypr_dir" ]]; then
    printf 'No puedo escribir en %s. Ejecuta este script desde tu terminal de Hyprland.\n' "$hypr_dir" >&2
    exit 1
fi

pending=$(mktemp "$hypr_dir/.desktop-mate-XXXXXX.lua")
trap 'rm -f -- "$pending"' EXIT
cp -p -- "$config" "$pending"

python3 - "$pending" <<'PY'
from pathlib import Path
import re
import sys

config = Path(sys.argv[1])
source = config.read_text(encoding="utf-8")
mini = '''-- Desktop Mate: ventana pequeña en modo pasivo.
hl.window_rule({
    name = "desktop-mate-overlay",
    match = { class = "(?i)^steam_app_3301060$" },
    float = true,
    pin = true,
    size = "460 520",
    max_size = "460 520",
    move = { "monitor_w - 484", "monitor_h - 560" },
    no_blur = true,
    no_focus = true,
    no_shortcuts_inhibit = true,
    suppress_event = "fullscreen maximize fullscreenoutput x11configurerequest",
})'''
pattern = r'(?m)^-- Desktop Mate: [^\n]*\nhl\.window_rule\(\{\n    name = "desktop-mate-overlay",\n[\s\S]*?^\}\)'
source, count = re.subn(pattern, lambda _: mini, source)
if count == 0:
    if 'name = "desktop-mate-overlay"' in source:
        raise SystemExit("Encontré una regla de Desktop Mate con un formato distinto.")
    source = source.rstrip() + "\n\n" + mini + "\n"
elif count != 1:
    raise SystemExit("Hay más de una regla de Desktop Mate. No apliqué cambios.")

if 'name = "desktop-mate-passive"' in source:
    old_toggle = (
        r"(?m)\n-- Permite usar el escritorio y recuperar los controles de la mascota con un atajo\.\n"
        r"local desktopMateClass = [^\n]+\n[\s\S]*?"
        r'^hl\.bind\("SUPER \+ SHIFT \+ M", function\(\)\n[\s\S]*?^end\)\n'
    )
    source, removed = re.subn(old_toggle, "\n", source)
    if removed != 1:
        raise SystemExit("No reconocí la versión anterior del atajo. No apliqué cambios.")

close_bind = '''hl.bind("SUPER + CTRL + SHIFT + M", hl.dsp.exec_cmd("pkill -TERM -x 'DesktopMate[.]exe'"))'''
if close_bind not in source:
    source = source.rstrip() + "\n\n" + close_bind + "\n"
config.write_text(source, encoding="utf-8")
PY

if ! cmp -s -- "$pending" "$config"; then
    Hyprland --verify-config --config "$pending"
    backup=$(mktemp "$hypr_dir/hyprland.lua.antes-desktop-mate-XXXXXX")
    cp -p -- "$config" "$backup"
    mv -T -- "$pending" "$config"
    printf 'Copia de seguridad: %s\n' "$backup"
fi

hyprctl reload
printf '%s\n' 'Desktop Mate queda en modo pasivo. Super + Ctrl + Mayús + M cierra la mascota.'
