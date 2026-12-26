#!/usr/bin/env bash
set -euo pipefail

here=$(realpath -- "$(dirname -- "$0")")
build_dir="$here/.build"
plugin="$build_dir/desktop-mate-click-through.so"
session=${HYPRLAND_INSTANCE_SIGNATURE:?Ejecuta este script desde tu sesión de Hyprland.}
unit="desktop-mate-prueba-${session##*_}"
config="${XDG_CONFIG_HOME:-$HOME/.config}/hypr/hyprland.lua"

loaded() {
    hyprctl plugin list | grep -F 'Plugin desktop-mate-click-through by ' >/dev/null
}

restore_passive() {
    hyprctl eval 'if desktopMateClickThrough then desktopMateClickThrough:set_enabled(false); desktopMateClickThrough = nil end' >/dev/null
    if loaded; then
        hyprctl plugin unload "$plugin"
    fi
}

case "${1:-probar}" in
    parar)
        restore_passive
        systemctl --user stop "$unit.timer" 2>/dev/null || true
        printf '%s\n' 'Desktop Mate vuelve al modo pasivo.'
        exit 0
        ;;
    mantener)
        loaded || { printf '%s\n' 'No hay una prueba activa.' >&2; exit 1; }
        systemctl --user stop "$unit.timer"
        printf '%s\n' 'Modo interactivo activo hasta que lo pares o recargues Hyprland.'
        exit 0
        ;;
    estado)
        hyprctl desktop-mate-region
        exit
        ;;
    probar) ;;
    *) printf 'Uso: %s [probar|estado|mantener|parar]\n' "$0" >&2; exit 2 ;;
esac

if loaded; then
    printf '%s\n' 'El complemento ya está cargado. Usa estado, mantener o parar.'
    exit 0
fi

if ! grep -Fxq -- '-- Desktop Mate: ventana pequeña en modo pasivo.' "$config"; then
    printf '%s\n' 'No encontré la regla pasiva de Desktop Mate. Aplica primero ajustar-desktop-mate-hyprland.sh.' >&2
    exit 1
fi

running_commit=$(hyprctl -j version | jq -r '.commit')
expected_commit=11cbc6c577b84ffb1edf4df3fc5b6128c3ae6947
if [[ "$running_commit" != "$expected_commit" ]] ||
   ! grep -Fq "$expected_commit" /usr/include/hyprland/src/version.h; then
    printf '%s\n' 'Esta prueba corresponde a Hyprland 0.57.2 con sus cabeceras de la misma versión.' >&2
    exit 1
fi

mkdir -p "$build_dir"
pending=$(mktemp "$build_dir/desktop-mate.XXXXXX")
trap 'rm -f -- "$pending"' EXIT
read -r -a flags <<< "$(pkg-config --cflags --libs hyprland xcb-shape)"
c++ -std=c++23 -O2 -Wall -Wextra -Wno-unused-parameter -fPIC -shared \
    "$here/click-through.cpp" "${flags[@]}" -o "$pending"
mv -T -- "$pending" "$plugin"

systemctl --user stop "$unit.timer" 2>/dev/null || true
systemd-run --user --quiet --collect --unit="$unit" --on-active=75s --timer-property=AccuracySec=1s \
    --setenv=HYPRLAND_INSTANCE_SIGNATURE="$session" \
    /usr/bin/bash "$here/probar.sh" parar

cleanup() {
    local result=$?
    rm -f -- "$pending"
    if (( result != 0 )); then
        restore_passive || true
        systemctl --user stop "$unit.timer" 2>/dev/null || true
    fi
}
trap cleanup EXIT

hyprctl plugin load "$plugin"
loaded || { printf '%s\n' 'Hyprland no cargó el complemento.' >&2; exit 1; }

hyprctl eval '
    desktopMateClickThrough = hl.window_rule({
        name = "desktop-mate-click-through-test",
        match = { class = "(?i)^steam_app_3301060$" },
        no_focus = false,
        no_follow_mouse = true,
        no_initial_focus = true,
        no_shortcuts_inhibit = true,
        suppress_event = "activate activatefocus fullscreen maximize fullscreenoutput x11configurerequest",
    })
'
printf '\n%s\n' 'Prueba activa durante 75 segundos. Abre Desktop Mate y prueba el clic derecho en el personaje y los clics sobre otras aplicaciones.'
printf '%s\n' 'Si funciona, ejecuta este script con mantener. Para volver al modo pasivo, usa parar.'
