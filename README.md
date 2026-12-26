# Desktop Mate en Hyprland

**SekaiPop no es un requisito.** Si usas Hyprland sin SekaiPop, sigue la instalación habitual y omite el script `ocultar-desktop-mate-sekaipop.py`. Ese script solo modifica el indicador de ventana activa de la barra de SekaiPop.

**Desarrollado y probado en CachyOS con Hyprland y SekaiPop (Quickshell).** Incluye un ajuste opcional para que la barra de SekaiPop ignore la mascota en el indicador de ventana activa.

## Estado de la versión 1.0

La versión 1.0 reúne las funciones principales de la integración: mascota flotante, clics que atraviesan la zona transparente e inicio desde Steam. Los clics se comprobaron en CachyOS con Hyprland 0.57.2. El tamaño adaptable sigue siendo opcional y experimental.

Complemento experimental de Hyprland para usar Desktop Mate como una mascota flotante sobre el escritorio. El personaje recibe los clics sobre su silueta y las zonas transparentes dejan usar las aplicaciones de debajo.

| Función | Comportamiento |
| --- | --- |
| Ventana flotante | Empieza a 460 × 520 px, en la esquina inferior derecha, fijada a los escritorios. |
| Clics | Hyprland consulta la forma X11 generada por GE-Proton para esta mascota. |
| Inicio desde Steam | Se puede activar el complemento al abrir Desktop Mate. |
| Rendimiento | El instalador configura 30 FPS y una cuota de CPU del 50 % de un procesador lógico. |
| Tamaño adaptable | Opcional. Usa la silueta visible como referencia y recupera el tamaño anterior si el ajuste falla. |
| Recuperación | **Super + Ctrl + Mayús + M** cierra Desktop Mate. |

## Compatibilidad comprobada

Los clics sobre la mascota y las aplicaciones se confirmaron en CachyOS, Hyprland **0.57.2** con el commit `11cbc6c`, Steam nativo, GE‑Proton **11-12** y [desktop-mate-linux](https://github.com/Mihnea8848/desktop-mate-linux). La prueba se hizo con un Acer Nitro V15 con RTX 4050 Laptop. El inicio automático y el tamaño adaptable se comprobaron mediante pruebas locales de configuración y simulaciones. El ajuste con avatares de distintas dimensiones está pendiente de una prueba de escritorio.

El complemento se compila contra las cabeceras de esa versión de Hyprland. Una versión diferente requiere revisar la API interna y recompilar. Se requiere Bash, Python 3, GCC con C++23, `pkg-config`, las cabeceras de Hyprland y de XCB Shape, `jq`, `curl` y una sesión de systemd de usuario.

## Instalación

1. Instala Desktop Mate en Steam. En una sesión de Hyprland, cierra Steam desde **Steam → Salir**.
2. Desde esta carpeta, instala GE‑Proton y el parche de Mihnea8848, y aplica la regla de ventana flotante.

   ```bash
   bash instalar-desktop-mate-hyprland.sh
   bash ajustar-desktop-mate-hyprland.sh
   ```

3. Prueba los clics primero. El complemento se compila localmente y la prueba vuelve al modo pasivo tras 75 segundos.

   ```bash
   bash probar.sh
   ```

4. Abre Steam y Desktop Mate. Comprueba el clic derecho en el personaje y los clics en otras aplicaciones. Puedes usar `bash probar.sh estado` para ver si se detectó una región. `bash probar.sh parar` vuelve al modo pasivo.
5. Con Steam cerrado, instala el arranque en cada apertura de Desktop Mate.

   ```bash
   bash activar-en-steam.sh
   ```

Si usas SekaiPop, puedes ocultar la mascota de su indicador de ventana activa con `python3 ocultar-desktop-mate-sekaipop.py`. En Ajustes → General, pulsa **Recargar SekaiPop** para aplicar el cambio. Este ajuste depende de la estructura de la barra y el script guarda un respaldo al modificarla.

### Tamaño adaptable

Para activarlo, cierra Steam y ejecuta `bash activar-en-steam.sh --adaptable`. Al cambiar de avatar, aparta el puntero de la mascota y enfoca otra ventana. Para volver a 460 × 520 px, usa `bash activar-en-steam.sh --fijo` con Steam cerrado.

## Cómo funciona

1. El parche **desktop-mate-linux** configura Proton y aporta la carga de modelos VRM. Se arranca con `DM_NO_BRIDGE=1` porque la sincronización de ventanas y cursor de ese proyecto depende de KWin.
2. GE‑Proton dibuja la ventana de Unity con transparencia y genera una región de entrada X Shape. El compositor seguía seleccionando la ventana XWayland por su rectángulo en el equipo probado. El complemento intercepta esa selección exclusivamente para la clase `Steam_app_3301060`.
3. Un hilo consulta y guarda la región X Shape fuera del bucle de entrada. Cuando el puntero cae fuera de esa región, el complemento repite la búsqueda ignorando Desktop Mate. Los clics pasan al escritorio si falta la región o si una máscara cubre casi todo el rectángulo.
4. El iniciador de Steam carga el complemento y habilita la interacción en esa sesión. Si falla la carga, la regla base mantiene la mascota en modo pasivo.
5. El modo adaptable consulta la silueta a intervalos. Al detectar un tamaño estable y dejar de interactuar con la mascota, ajusta la ventana y conserva su anclaje inferior derecho. Si el personaje se recorta tras cambiar el tamaño, recupera el anterior.

## Créditos

- **[infiniteloop Co., Ltd.](https://store.steampowered.com/app/3301060/Desktop_Mate/)**, creadores de Desktop Mate.
- **[@Mihnea8848](https://github.com/Mihnea8848/desktop-mate-linux)**, autor de desktop-mate-linux, el parche original que se usa como dependencia.
- **[@GloriousEggroll y colaboradores](https://github.com/GloriousEggroll/proton-ge-custom)**, GE‑Proton. El trabajo de Wine sobre transparencias y regiones de entrada hace posible detectar la silueta.
- **[@Zombie-W33D](https://github.com/Zombie-W33D/hyprland-clickthrough)**, referencia técnica sobre el paso de clics con X Shape en Hyprland.
- **[Hyprland](https://github.com/hyprwm/Hyprland)**, API de complementos y reglas de ventanas.
- **[@Blapples](https://github.com/Blapples/SekaiPop)** y **[Quickshell](https://github.com/quickshell-mirror/quickshell)**, panel donde se probó el filtro opcional.

El repositorio contiene el código de integración y su documentación. Los avatares, el juego, el parche de Desktop Mate y GE‑Proton se obtienen de sus respectivos autores.

Licencia del código de integración: [GPL-3.0-or-later](LICENSE).

## Asistencia en el desarrollo

La integración se desarrolló con ayuda de Codex (OpenAI) en la implementación, la depuración, las pruebas locales y la documentación. Peperon400 probó en su equipo la interacción con la mascota y los clics sobre las aplicaciones de debajo.
