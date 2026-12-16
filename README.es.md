<p align="center"><img src="docs/AppIcon.png" width="160" alt="Icono de iMacLink"></p>

# iMacLink

> 🧟 Al estilo Frankenstein: **tu MacBook es el cerebro**, **tu iMac es el cuerpo**.

Usa un iMac antiguo (5K u otro) como **pantalla externa por cable** de un Mac reciente, en la línea de apps como RetinaRelay o Luna Display. El teclado y el ratón del iMac también pueden controlar el Mac: cierra la tapa del MacBook y el iMac se convierte en un puesto de trabajo completo.

Por Lucas Aymard · versión 0.5.1 · prototipo sin garantía · interfaz en 18 idiomas, inglés por defecto.

🇬🇧 [English](README.md) · 🇫🇷 [Français](README.fr.md) · 🇩🇪 [Deutsch](README.de.md) · 🇪🇸 **Español** · 🇮🇹 [Italiano](README.it.md) · 🇧🇷 [Português](README.pt-BR.md) · 🇯🇵 [日本語](README.ja.md) · 🇨🇳 [简体中文](README.zh-Hans.md)

## Funciones

- **Pantalla extendida o duplicada**: una pantalla virtual «iMac 5K» (2560×1440 @2x) en el Mac, mostrada a pantalla completa en el iMac. La posición (izquierda, derecha, arriba, abajo) y el nombre de la pantalla se pueden personalizar.
- **Calidad de imagen que se adapta**: BC7 60 fps → BC1 60 fps → BC1 30 fps → HEVC 60 fps, elegida automáticamente según lo que soporte la conexión, o fijada a mano. Solo se envían las teselas de 64×64 que cambian.
- **Baja latencia**: la GPU del iMac lee los bloques BC7/BC1 tal cual, sin nada que decodificar. El cursor no forma parte de la imagen: su posición se envía a 250 Hz y el iMac dibuja el suyo.
- **Sonido** del Mac en los altavoces del iMac, sin instalar ningún controlador (captura Core Audio, macOS 14.2+), con el volumen del Mac transmitido.
- **Teclado y ratón del iMac → Mac**: puntero, clics, desplazamiento suave del trackpad o del Magic Mouse, teclado y teclas modificadoras.
- **Ajustes del iMac desde el Mac**: brillo, reposo, sonido, apertura al iniciar sesión, ajustes de energía recomendados… sin teclado en el iMac.
- **Energía**, como caffeinate o Amphetamine: mantener el Mac despierto, mantener su pantalla encendida, modo tapa cerrada para MacBook (ver más abajo).
- **Reconexión fiable**: tras el reposo, el Mac se reconecta primero a la última dirección conocida (alrededor de 1 s) y luego por Bonjour; una conexión medio muerta se detecta en 4 s; el iMac se puede despertar por Ethernet (Wake-on-LAN).
- **Primero el cable**: Thunderbolt Bridge o Ethernet. La Wi-Fi nunca se confunde con un cable y está desactivada por defecto.
- **18 idiomas**: 🇬🇧 🇫🇷 🇩🇪 🇪🇸 🇮🇹 🇧🇷 🇳🇱 🇵🇱 🇹🇷 🇷🇺 🇸🇦 (de derecha a izquierda) 🇮🇳 🇧🇩 🇮🇩 🇯🇵 🇰🇷 🇨🇳 🇹🇼. El iMac sigue el idioma del Mac.
- **Diagnóstico**: estadísticas en directo, registros en ambos lados, exportación del diagnóstico con un clic.

## Cómo funciona

```
 Main Mac (Host)                                          iMac (Viewer)
 ───────────────                                          ─────────────
 Virtual display "iMac 5K" 2560×1440 @2x                  Full-screen window
        │ ScreenCaptureKit (BGRA 5120×2880)                      ▲
        ▼                                                        │ Metal: BC7/BC1 read as-is
 Quality rung chosen automatically:                              │ by the GPU, HEVC decoded in hardware
   BC7 60 fps → BC1 60 fps → BC1 30 fps → HEVC 60 fps            │
        │ 64×64 tile diff + LZ4 (BC)                             │
        ▼                                                        │
 TCP over Thunderbolt Bridge / Ethernet ────────────────────────►┘
 Separate control channel: cursor 250 Hz, ping 60 Hz, sound, volume, display sleep,
 iMac settings driven from the Mac, iMac keyboard and mouse → Mac
```

Cada segundo, el Mac comprueba si la conexión aguanta (imágenes perdidas, tiempo de ida y vuelta). Baja un escalón cuando le cuesta y vuelve a subir cuando el escalón superior cabe en el ancho de banda medido, con una pausa para no ir arriba y abajo. Un escalón que ha aguantado 30 s se recuerda para esa conexión y se reutiliza la vez siguiente.

## Instalación

1. Descarga **iMacLink-x.y.z.dmg** desde la [última versión](https://github.com/lucasaym/imaclink/releases/latest) y ábrelo.
2. En tu Mac principal, arrastra **iMacLink Host** a Aplicaciones. En el iMac, arrastra **iMacLink Viewer** a Aplicaciones.
3. Conecta los dos Mac con un cable Thunderbolt o Ethernet y abre las dos apps.

**Primer arranque.** Las apps aún no están notarizadas por Apple, así que macOS bloquea cada una una vez:
- macOS 15 Sequoia o posterior: abre la app, cierra el mensaje, ve a *Ajustes del Sistema › Privacidad y seguridad* y haz clic en **Abrir igualmente**.
- macOS 14 o anterior (por ejemplo, el iMac): haz clic en la app con la tecla Control pulsada, elige *Abrir* y luego *Abrir* otra vez.

**Permisos en el Mac.** Permite la *Grabación de pantalla* cuando macOS lo pida y vuelve a abrir iMacLink Host. Para el sonido, macOS también pide grabar el audio del sistema. Para controlar el Mac con el teclado y el ratón del iMac: *Accesibilidad*. El panel indica lo que falta, con un botón hacia el ajuste correcto.

| | Mac principal (iMacLink Host) | iMac (iMacLink Viewer) |
|---|---|---|
| Hardware | Mac con Apple silicon | iMac Intel (desarrollado y probado en un 5K de 2015, iMac17,1) |
| macOS | 13 Ventura o posterior (14.2+ para el sonido) | 12.3 Monterey o posterior |

## Cableado

| Conexión | Ancho de banda útil | Resultado |
|---|---|---|
| **Thunderbolt** (Thunderbolt Bridge) | ~8–10 Gbit/s | BC7 a 60 fps en 5K nativo. Un iMac de 2015 tiene Thunderbolt 2: adaptador de Apple Thunderbolt 3 (USB-C) a Thunderbolt 2 + cable Thunderbolt 2 |
| **Ethernet gigabit**, directo | 1 Gbit/s | BC7 en el escritorio, BC1 o HEVC cuando hay mucho movimiento |
| Wi-Fi | variable | desactivada por defecto en ambos lados |

Con un cable directo, macOS asigna direcciones 169.254.x.x y Bonjour encuentra el iMac solo. Si la detección falla:

```bash
open -a "iMacLink Host" --args --viewer 169.254.x.x
```

## Configuración recomendada del iMac

1. Panel del Mac › **iMac** (o ⌘, en el Viewer) → **Aplicar los ajustes de energía recomendados…** (contraseña que se escribe en el iMac) y **Abrir el Viewer al iniciar sesión**.
2. *Preferencias del Sistema › Usuarios y grupos › Opciones de inicio de sesión* → **inicio de sesión automático** (no es posible con FileVault activado).
3. *Preferencias del Sistema › Seguridad y privacidad › General* → desmarca **Solicitar contraseña** tras el reposo o el salvapantallas. Si no, al despertar, la pantalla de bloqueo del iMac tapa la imagen del Mac.

## Modo tapa cerrada (MacBook)

Conectado a la corriente, macOS puede mantener un MacBook despierto con la tapa cerrada (el modo de pantalla cerrada de Apple). **Con batería, cerrar la tapa siempre lo pone en reposo**, salvo con `pmset disablesleep 1`, que requiere permisos de administrador.

*Energía del Mac › Instalar autorización…* escribe una sola vez `/etc/sudoers.d/imaclink` (verificado con `visudo`), limitado exactamente a estos dos comandos:

```
<tu-usuario> ALL=(root) NOPASSWD: /usr/bin/pmset -a disablesleep 0, /usr/bin/pmset -a disablesleep 1
```

El modo tapa cerrada solo mantiene el Mac despierto durante la transmisión. Se desactiva solo 2 minutos después de desconectar el iMac, por debajo del 20 % de batería, con calor crítico y al cerrar la app; si la app se ha bloqueado, el reposo normal se restablece en el siguiente arranque. *Quitar autorización…* borra la regla. Para restablecerlo todo a mano: `sudo pmset -a disablesleep 0`.

## Diagnóstico

- Registros: `~/Library/Logs/iMacLink/Host.log` (Mac) y `Viewer.log` (iMac).
- Panel del Host › Avanzado › **Exportar diagnóstico…**: un zip en el escritorio con los dos registros y un resumen.
- En el iMac, la tecla **i** (o ⌃⌥⌘I): estadísticas en pantalla (escalón, imágenes por segundo, ancho de banda, tiempo de procesamiento, búfer de audio).

## Limitaciones

- Es un prototipo, no probado en todas las configuraciones. Si algo no funciona como debería, abre un issue con el zip de diagnóstico.
- La pantalla virtual usa una API privada de CoreGraphics (`CGVirtualDisplay`), la misma que DeskPad y BetterDisplay. Una actualización de macOS puede romperla.
- El sonido requiere macOS 14.2 en el Mac. No hay micrófono en el otro sentido.
- Teclado del iMac: ⌘Tab, Spotlight, Mission Control y los demás atajos del sistema los captura el iMac antes que el Viewer. Los códigos de tecla son físicos: usa la misma distribución de teclado en los dos Mac.
- Wake-on-LAN solo funciona por Ethernet, con `womp 1` en el iMac (incluido en los ajustes recomendados). El MacBook no se puede despertar desde el iMac.
- En modo duplicado, la imagen se estira si las dos pantallas tienen formatos distintos.

## Desarrollo

Compilación desde el código fuente, versiones y herramientas de prueba: consulta el [README en inglés](README.md#development).

## Licencia

MIT, ver [LICENSE](LICENSE). © 2026 Lucas Aymard.
