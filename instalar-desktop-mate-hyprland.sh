#!/usr/bin/env bash
set -euo pipefail

if [[ ${XDG_SESSION_TYPE:-} != wayland || ${XDG_CURRENT_DESKTOP:-} != *Hyprland* ]]; then
    printf '%s\n' 'Inicia sesión en Hyprland antes de ejecutar este instalador.' >&2
    exit 1
fi

if pgrep -u "$UID" -x steam >/dev/null; then
    printf '%s\n' 'Cierra Steam desde Steam → Salir y ejecuta el instalador otra vez.' >&2
    exit 1
fi

steam_dir="$HOME/.local/share/Steam"
if [[ ! -f "$steam_dir/steamapps/appmanifest_3301060.acf" ]]; then
    printf '%s\n' 'Instala Desktop Mate en Steam antes de aplicar el parche.' >&2
    exit 1
fi

work_dir=$(mktemp -d)
trap 'rm -rf -- "$work_dir"' EXIT
version=GE-Proton11-12
asset="$version-x86_64"
proton_dir="$steam_dir/compatibilitytools.d"
release="https://github.com/GloriousEggroll/proton-ge-custom/releases/download/$version"
if [[ ! -f "$proton_dir/$version/compatibilitytool.vdf" ]]; then
    printf 'Descargando %s desde GitHub…\n' "$asset"
    curl -fsSL --retry 2 -o "$work_dir/$asset.sha512sum" "$release/$asset.sha512sum"
    curl -fL --retry 2 -o "$work_dir/$asset.tar.gz" "$release/$asset.tar.gz"
    (cd "$work_dir" && sha512sum -c "$asset.sha512sum")
    mkdir "$work_dir/proton"
    tar -xzf "$work_dir/$asset.tar.gz" -C "$work_dir/proton" --strip-components=1
    test -f "$work_dir/proton/compatibilitytool.vdf"
    mkdir -p "$proton_dir"
    mv -T -- "$work_dir/proton" "$proton_dir/$version"
fi

curl -fsSL --retry 2 -o "$work_dir/desktop-mate-get.sh" \
    https://raw.githubusercontent.com/Mihnea8848/desktop-mate-linux/main/get.sh
sh "$work_dir/desktop-mate-get.sh"

launcher="${XDG_DATA_HOME:-$HOME/.local/share}/desktop-mate-linux/current/launch.sh"
test -x "$launcher"
python3 - "$steam_dir" "$launcher" <<'PY'
import os
from pathlib import Path
import re
import sys
import tempfile

steam = Path(sys.argv[1])
launcher = sys.argv[2]
original = f"{launcher} %command%".encode()
limited = b"DM_NO_BRIDGE=1 DM_FPS=30 systemd-run --user --scope -p CPUQuota=50% " + original
escaped_quote = bytes((92, 34))
quoted = escaped_quote + launcher.encode() + escaped_quote + b" %command%"
option = re.compile(
    rb'(?m)^([ 	]*"LaunchOptions"[ 	]+")'
    + rb"(?:" + re.escape(original) + rb"|" + re.escape(quoted) + rb')(")'
)
updated = 0

for config in steam.glob("userdata/*/config/localconfig.vdf"):
    contents = config.read_bytes()
    result, count = option.subn(lambda match: match[1] + limited + match[2], contents)
    if count == 1:
        with tempfile.NamedTemporaryFile(dir=config.parent, delete=False) as pending:
            pending.write(result)
        os.chmod(pending.name, config.stat().st_mode & 0o777)
        os.replace(pending.name, config)
        updated += 1
    elif limited in contents:
        updated += 1

if not updated:
    raise SystemExit(
        "Parche instalado. Para aplicar el límite, pega esta línea en Steam → "
        "Desktop Mate → Propiedades → Opciones de lanzamiento:\n"
        + limited.decode()
    )
PY
printf '%s\n' 'Modo experimental para Hyprland configurado a 30 FPS, con límite de CPU y sin integración con las ventanas.'
printf '%s\n' 'Abre Steam y ejecuta Desktop Mate. Si es el primer arranque, ciérralo y vuelve a abrirlo.'
