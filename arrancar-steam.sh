#!/usr/bin/env bash

# Las bibliotecas de Steam/Proton solo deben afectar al juego.
hypr() {
    /usr/bin/env -u LD_PRELOAD -u LD_LIBRARY_PATH timeout 5s hyprctl "$@"
}

enable_clicks() {
    [[ ${XDG_CURRENT_DESKTOP:-} == *Hyprland* && -n ${HYPRLAND_INSTANCE_SIGNATURE:-} ]] || return 1
    local config="${XDG_CONFIG_HOME:-$HOME/.config}/hypr/hyprland.lua"
    grep -Fxq -- '-- Desktop Mate: ventana pequeña en modo pasivo.' "$config" || return 1

    local running_commit
    running_commit=$(hypr -j version | jq -er '.commit') || return 1
    [[ "$running_commit" == "11cbc6c577b84ffb1edf4df3fc5b6128c3ae6947" ]] || return 1

    local unit="desktop-mate-prueba-${HYPRLAND_INSTANCE_SIGNATURE##*_}"
    /usr/bin/env -u LD_PRELOAD -u LD_LIBRARY_PATH timeout 3s \
        systemctl --user stop "$unit.timer" "$unit.service" 2>/dev/null || true
    if ! hypr plugin list | grep -F 'Plugin desktop-mate-click-through by ' >/dev/null; then
        local plugin
        plugin="$(dirname -- "${BASH_SOURCE[0]}")/desktop-mate-click-through.so"
        hypr plugin load "$plugin" || return 1
        hypr plugin list | grep -F 'Plugin desktop-mate-click-through by ' >/dev/null || return 1
    fi

    hypr eval '
        if desktopMateClickThrough then
            desktopMateClickThrough:set_enabled(true)
            return
        end
        desktopMateClickThrough = hl.window_rule({
            name = "desktop-mate-click-through-steam",
            match = { class = "(?i)^steam_app_3301060$" },
            no_focus = false,
            no_follow_mouse = true,
            no_initial_focus = true,
            no_shortcuts_inhibit = true,
            suppress_event = "activate activatefocus fullscreen maximize fullscreenoutput x11configurerequest",
        })
    '
}

configure_adaptive_size() {
    local install_dir
    install_dir=$(dirname -- "${BASH_SOURCE[0]}")
    if [[ ! -f "$install_dir/tamano-adaptable" ]]; then
        hypr eval 'if desktopMateAdaptiveSizing then desktopMateAdaptiveSizing:set_enabled(false) end' >/dev/null
        return
    fi

    if ! hypr -j desktop-mate-region | jq -e 'type == "object"' >/dev/null; then
        printf '%s\n' 'La versión activa del complemento todavía no admite tamaño adaptable.'
        return
    fi

    hypr eval '
        if desktopMateAdaptiveSizing then
            desktopMateAdaptiveSizing:set_enabled(true)
            return
        end
        desktopMateAdaptiveSizing = hl.window_rule({
            name = "desktop-mate-adaptive-size",
            match = { class = "(?i)^steam_app_3301060$" },
            max_size = "720 780",
        })
    ' || return
    /usr/bin/env -u LD_PRELOAD -u LD_LIBRARY_PATH python3 "$install_dir/tamano-adaptable.py" &
}

state_dir="${XDG_STATE_HOME:-$HOME/.local/state}/desktop-mate-click-through-hyprland"
if mkdir -p -- "$state_dir"; then
    {
        if enable_clicks; then
            printf '%s\n' 'Complemento activo durante este arranque.'
            configure_adaptive_size
        else
            printf '%s\n' 'Complemento no disponible. Desktop Mate arranca con la regla pasiva.'
        fi
    } > "$state_dir/arranque.log" 2>&1
fi

# Las opciones originales de Steam empiezan por variables de entorno.
exec /usr/bin/env "$@"
