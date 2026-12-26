#!/usr/bin/env python3
"""Oculta Desktop Mate del indicador de ventana activa de Sekaipop."""

import os
from pathlib import Path
import shutil
import stat
import tempfile
from time import strftime

ORIGINAL = """    readonly property var focusedWindow: Hyprland.activeToplevel?.workspace?.id === activeWorkspace
    ? Hyprland.activeToplevel
    : null
"""

REPLACEMENT = """    readonly property var focusedWindow: {
        const window = Hyprland.activeToplevel
        if (!window || window.workspace?.id !== activeWorkspace)
            return null

        const appIds = [window.wayland?.appId, window.lastIpcObject?.class,
                        window.lastIpcObject?.initialClass]
        const isDesktopMate = appIds.some(id => (id ?? "").toLowerCase() === "steam_app_3301060")
        return isDesktopMate ? null : window
    }
"""


def patch_bar(bar):
    source = bar.read_text(encoding="utf-8")
    if REPLACEMENT in source:
        return None
    if source.count(ORIGINAL) != 1:
        raise ValueError("No encontré el indicador esperado en esta versión de Sekaipop.")

    updated = source.replace(ORIGINAL, REPLACEMENT, 1)
    backup = bar.with_name(f"{bar.name}.antes-desktop-mate-{strftime('%Y%m%d-%H%M%S')}")
    if backup.exists():
        raise FileExistsError(f"Ya existe la copia de seguridad {backup}.")
    shutil.copy2(bar, backup)

    with tempfile.NamedTemporaryFile(
        mode="w", encoding="utf-8", dir=bar.parent, prefix=".sekaipop-", delete=False
    ) as pending:
        temporary_bar = Path(pending.name)
        try:
            pending.write(updated)
            pending.close()
            temporary_bar.chmod(stat.S_IMODE(bar.stat().st_mode))
            temporary_bar.replace(bar)
        finally:
            temporary_bar.unlink(missing_ok=True)
    return backup


if __name__ == "__main__":
    config_dir = Path(os.environ.get("XDG_CONFIG_HOME") or Path.home() / ".config")
    bar = config_dir / "quickshell/sekaipop/modules/sekai/bar/Bar.qml"
    try:
        backup = patch_bar(bar)
    except (OSError, ValueError) as error:
        raise SystemExit(f"No se pudo aplicar el ajuste: {error}") from None
    if backup is None:
        print("El indicador de Sekaipop ya ignora Desktop Mate.")
    else:
        print(f"Desktop Mate oculto del indicador de ventana activa. Copia de seguridad: {backup}")
