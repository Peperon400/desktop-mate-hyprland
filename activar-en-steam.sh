#!/usr/bin/env bash
set -euo pipefail

here=$(realpath -- "$(dirname -- "$0")")
steam_dir="$HOME/.local/share/Steam"
install_dir="${XDG_DATA_HOME:-$HOME/.local/share}/desktop-mate-click-through-hyprland"
config="${XDG_CONFIG_HOME:-$HOME/.config}/hypr/hyprland.lua"
expected_commit=11cbc6c577b84ffb1edf4df3fc5b6128c3ae6947
mode=${1:-}
case "$mode" in
    ""|--adaptable|--fijo) ;;
    *) printf 'Uso: %s [--adaptable|--fijo]\n' "$0" >&2; exit 2 ;;
esac

if pgrep -u "$UID" -x steam >/dev/null; then
    printf '%s\n' 'Cierra Steam desde Steam → Salir y ejecuta el instalador otra vez.' >&2
    exit 1
fi
if ! grep -Fxq -- '-- Desktop Mate: ventana pequeña en modo pasivo.' "$config"; then
    printf '%s\n' 'Aplica primero ajustar-desktop-mate-hyprland.sh para guardar el modo pasivo.' >&2
    exit 1
fi
if ! running_version=$(hyprctl -j version); then
    printf '%s\n' 'No pude consultar la sesión de Hyprland. Ejecuta el instalador desde Kitty en esa sesión.' >&2
    exit 1
fi
if [[ "$(jq -er '.commit' <<< "$running_version")" != "$expected_commit" ]] ||
   ! grep -Fq "$expected_commit" /usr/include/hyprland/src/version.h; then
    printf '%s\n' 'El complemento requiere Hyprland 0.57.2 y las cabeceras de esa misma versión.' >&2
    exit 1
fi

mkdir -p -- "$install_dir"
build=$(mktemp -d "$install_dir/.instalar-XXXXXX")
trap 'rm -rf -- "$build"' EXIT
read -r -a flags <<< "$(pkg-config --cflags --libs hyprland xcb-shape)"
c++ -std=c++23 -O2 -Wall -Wextra -Wno-unused-parameter -fPIC -shared \
    "$here/click-through.cpp" "${flags[@]}" -o "$build/desktop-mate-click-through.so"
install -m 755 -- "$here/arrancar-steam.sh" "$build/arrancar-steam.sh"
install -m 644 -- "$here/tamano-adaptable.py" "$build/tamano-adaptable.py"

if [[ "$mode" == --adaptable ]] &&
   hyprctl plugin list | grep -F 'Plugin desktop-mate-click-through by ' >/dev/null; then
    hyprctl eval 'if desktopMateClickThrough then desktopMateClickThrough:set_enabled(false); desktopMateClickThrough = nil end' >/dev/null
    for previous in "$install_dir/desktop-mate-click-through.so" "$here/.build/desktop-mate-click-through.so"; do
        hyprctl plugin unload "$previous" >/dev/null 2>&1 || true
        if ! hyprctl plugin list | grep -F 'Plugin desktop-mate-click-through by ' >/dev/null; then
            break
        fi
    done
    if hyprctl plugin list | grep -F 'Plugin desktop-mate-click-through by ' >/dev/null; then
        printf '%s\n' 'El ajuste nuevo se cargará al volver a iniciar sesión en Hyprland.'
    fi
fi

mv -T -- "$build/desktop-mate-click-through.so" "$install_dir/desktop-mate-click-through.so"
mv -T -- "$build/arrancar-steam.sh" "$install_dir/arrancar-steam.sh"
mv -T -- "$build/tamano-adaptable.py" "$install_dir/tamano-adaptable.py"
case "$mode" in
    --adaptable) touch "$install_dir/tamano-adaptable" ;;
    --fijo) rm -f -- "$install_dir/tamano-adaptable" ;;
esac

if pgrep -u "$UID" -x steam >/dev/null; then
    printf '%s\n' 'Steam se abrió durante la instalación. Ciérralo por completo y vuelve a ejecutar el instalador.' >&2
    exit 1
fi

python3 - "$steam_dir" "$install_dir/arrancar-steam.sh" <<'PY'
import os
from pathlib import Path
import re
import shlex
import shutil
import stat
import sys
import tempfile
import time

app = re.compile(rb'(?m)^([ \t]*)"3301060"[ \t]*\r?\n\1\{[ \t]*\r?\n(?P<body>[\s\S]*?)^\1\}[ \t]*\r?$')
option = re.compile(rb'(?m)^[ \t]*"LaunchOptions"[ \t]+"(?P<value>(?:[^"\\\r\n]|\\[^\r\n])*)"[ \t]*\r?$')
steam = Path(sys.argv[1])
command = shlex.quote(sys.argv[2]).encode()
prefix = command.replace(b'\\', b'\\\\').replace(b'"', b'\\"') + b" "
updates = []
already_set = False

for config in steam.glob("userdata/*/config/localconfig.vdf"):
    contents = config.read_bytes()
    candidates = []
    for app_block in app.finditer(contents):
        launch = option.search(app_block["body"])
        if not launch:
            continue
        value = launch["value"]
        if b"desktop-mate-linux/" in value and b"%command%" in value:
            candidates.append((app_block.start("body") + launch.start("value"), value))
    if len(candidates) > 1:
        raise SystemExit("Encontré varias opciones de Desktop Mate en el mismo perfil.")
    if not candidates:
        continue
    start, value = candidates[0]
    if value.startswith(prefix):
        already_set = True
        continue
    if b"desktop-mate-click-through-hyprland/arrancar-steam.sh" in value:
        raise SystemExit("El perfil usa un iniciador de Desktop Mate que está en otra ruta.")
    updates.append((config, contents, contents[:start] + prefix + contents[start:]))

if not updates and not already_set:
    raise SystemExit("No encontré Desktop Mate configurado con el parche en Steam.")

for config, original, updated in updates:
    if config.read_bytes() != original:
        raise SystemExit("Steam acaba de modificar su configuración. Ciérralo y vuelve a intentarlo.")
    stamp = time.strftime("%Y%m%d-%H%M%S")
    backup = config.with_name(f"{config.name}.antes-desktop-mate-auto-{stamp}")
    if not backup.exists():
        shutil.copy2(config, backup)
    with tempfile.NamedTemporaryFile(dir=config.parent, delete=False) as pending:
        pending.write(updated)
    os.chmod(pending.name, stat.S_IMODE(config.stat().st_mode))
    os.replace(pending.name, config)
    print(f"Copia de las opciones anteriores: {backup}")

print("Cada vez que abras Desktop Mate en Steam se activarán sus clics en Hyprland.")
PY
