# FSQ Sender

Hook de servidor de DCS World para [Flight Squad](https://flightsquad.net). Envía al sitio el estado del servidor, los
jugadores en línea y los eventos de la partida (despegues, derribos, aterrizajes, reabastecimiento...), para que tu
escuadrón obtenga horas de vuelo, estadísticas y presencia en las misiones ATO sin que nadie escriba nada.

> Complemento de flightsquad.net. Solo funciona con un servidor registrado en la página de tu escuadrón (el token del
> servidor se obtiene allí): 1 servidor en el plan gratuito, más con **Squad Pro**. "Flight Squad" y sus logotipos no están cubiertos por la licencia MIT.

Idiomas: [English](README.md) · [Português](README.pt-BR.md) · Español · [Русский](README.ru.md)

## Instalar (recomendado): el menú de configuración

Abre PowerShell en el PC del servidor DCS y ejecuta:

```powershell
irm https://flightsquad.net/fsq | iex

# o, directamente desde GitHub:
irm https://raw.githubusercontent.com/brunonakai/fsq-sender/main/tools/fsq-setup.ps1 | iex
```

El menú (con colores y flechas) encuentra tus carpetas `Saved Games\DCS*`, instala o actualiza el hook, pide el token, el
intervalo y las opciones, muestra el estado, busca versiones nuevas y desinstala. Habla portugués, inglés, español y
ruso: usa siempre el idioma de Windows. Nunca actualiza por su cuenta: siempre
confirmas tú. Puedes leer el script antes, es un único archivo de texto: [`tools/fsq-setup.ps1`](tools/fsq-setup.ps1).

## Instalar manualmente

1. Copia `hook/FlightSquadHook.lua` a `Saved Games\DCS\Scripts\Hooks\` (crea `Hooks` si no existe).
2. Copia `hook/FlightSquad.example.lua` a `Saved Games\DCS\Config\FlightSquad.lua` (la carpeta es **Config**, no
   Scripts) y pega el token del servidor. El token se muestra una sola vez: página del escuadrón > Servidores DCS >
   Gestionar servidores > Añadir.
3. Inicia el servidor y una misión multijugador. Busca `FLIGHTSQUAD ... hook ativo` en `dcs.log`.
4. La página del escuadrón muestra el servidor **En línea** en unos 30 s.

Requisitos: Windows 10/11 (usa el `curl.exe` que ya incluye Windows) y el token del servidor.

Usa **un token por servidor** (botón Añadir servidor): dos servidores con el mismo token son rechazados.

## Configuración (`Config\FlightSquad.lua`)

| Clave | Por defecto | Significado |
|---|---|---|
| `token` | - | Token del servidor (`fsq_...`). |
| `url` | URL de ingesta del sitio | Debe ser `https`. |
| `interval` | `15` | Segundos entre envíos (mínimo 10). |
| `skip_server_player` | `true` | Servidor dedicado: no cuenta al "jugador" del propio servidor. |
| `hide_commands` | `true` | Los comandos `-fsq` (y los códigos de vinculación) no aparecen en el chat público; `false` para mostrarlos. |
| `language` | `auto` | Opcional. Idioma de los mensajes del chat en el juego: `auto` usa el idioma del perfil de cada piloto en el sitio (inglés si no está vinculado); `pt`, `en`, `es` o `ru` impone un idioma para todos. |
| `slot_lock` | `true` | Avanzado, fuera del menú. En una misión ATO del servidor, el piloto solo entra en su propia plaza; `false` lo desactiva. |
| `slot_lock_exempt` | `{}` | Avanzado, fuera del menú. UCIDs que siempre pueden entrar en cualquier plaza. |
| `slot_kick` | `true` | Con el bloqueo activo, quien ya está en una plaza que no es la suya pasa a espectador; `false` lo deja donde está. |

## Qué hace

- Cada `interval` segundos envía estado, jugadores y eventos por HTTPS. Un ayudante de PowerShell oculto (abierto una
  vez al cargar la misión) hace el POST con `curl.exe`; el hook solo escribe archivos, así que la simulación nunca se bloquea.
- El hook solo actúa en el DCS que aloja el servidor: en un PC que es solo cliente no hace nada.
- Los pilotos vinculan su cuenta en el chat del juego: `-fsq link CODIGO`, `-fsq status`, `-fsq unlink`, `-fsq help`.
  El hook responde solo al piloto que escribió. Al entrar, muestra el estado del vínculo automáticamente.
  Con `hide_commands` activado (por defecto), los demás jugadores no ven los comandos `-fsq` en el chat.
- **Bloqueo de plaza** (misiones ATO): el piloto debe haber hecho check-in en el sitio, vinculado su cuenta DCS y entrar
  en su propia plaza. La plaza se reconoce por el campo **PILOT** de la unidad en el editor de misiones (`MANILA 1-1`); el CALLSIGN no cuenta.
  En aeronaves con tripulación, cada uno solo entra en el puesto de su check-in (piloto, segundo asiento o resto de la tripulación).
  Combined Arms (vehículos y comandante) también se bloquea: solo entran los UCID de `slot_lock_exempt`. Los espectadores nunca se bloquean. Sin reglas recientes, con un error o con el sitio
  caído, no se bloquea a nadie.
- Horas de vuelo diurnas/nocturnas (amanecer y atardecer por mapa, aproximados), reabastecimiento en vuelo, horas en
  Combined Arms y K/D con fuego amigo por separado.
- El token y los registros se quedan en tu PC: `Config\FlightSquad.lua` y `Logs\FlightSquad\` (el token no va en una línea de comandos).
- Líneas de registro del hook: `dcs.log`, filtro `FLIGHTSQUAD`.

## Convivencia con otros mods y scripts

Cada hook registra sus propios callbacks de DCS y este usa solo variables locales, así que normalmente convive con SRS,
Tacview, LotATC, DCSServerBot y otros. Conviene saber:

- Si otra herramienta también bloquea plazas, cualquiera de las dos puede impedir la entrada de un piloto. Pon
  `slot_lock = false` para dejar las plazas a la otra.
- Necesita un proceso PowerShell oculto; un antivirus muy estricto que bloquee PowerShell impide el envío (el hook
  registra un aviso).
- Añade un pequeño oyente en el entorno de scripts de la misión para los contactos de reabastecimiento. No modifica
  `MissionScripting.lua`.

Aún no se ha probado junto con otros mods; los informes son bienvenidos en las issues.

## Seguridad

El hook nunca cambia la partida y nunca tumba el servidor: toda llamada está protegida. Lo que falla se registra y se
omite. No hay actualización automática a propósito: el código que se ejecuta dentro de tu servidor solo debe cambiar
cuando tú decidas.

## Licencia

MIT, ver [LICENSE](LICENSE).
