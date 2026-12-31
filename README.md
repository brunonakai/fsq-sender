# FSQ Sender

DCS World server hook for [Flight Squad](https://flightsquad.net). It sends your server's status, online players and
match events (takeoffs, kills, landings, refueling...) to the site, so your squadron gets flight hours, statistics and
ATO mission presence without anyone typing anything.

> Companion of flightsquad.net. It only works with a server registered on your squadron's page (you get a server
> token there): 1 server on the free plan, more with **Squad Pro**. "Flight Squad" and its logos are not covered by the MIT license.

Languages: English · [Português](README.pt-BR.md) · [Español](README.es.md) · [Русский](README.ru.md)

## Install (recommended): the setup menu

Open PowerShell on the DCS server PC and run:

```powershell
irm https://flightsquad.net/fsq | iex

# or, straight from GitHub:
irm https://raw.githubusercontent.com/brunonakai/fsq-sender/main/tools/fsq-setup.ps1 | iex
```

The menu (colors, arrow keys) finds your `Saved Games\DCS*` folders, installs or updates the hook, asks for the token,
send interval and options, shows the status, checks for new versions and uninstalls. It speaks Portuguese, English,
Spanish and Russian: it always uses the Windows language. It never updates by itself: you always confirm.
Read the script first if you like, it is a single plain-text file: [`tools/fsq-setup.ps1`](tools/fsq-setup.ps1).

## Install manually

1. Copy `hook/FlightSquadHook.lua` to `Saved Games\DCS\Scripts\Hooks\` (create `Hooks` if needed).
2. Copy `hook/FlightSquad.example.lua` to `Saved Games\DCS\Config\FlightSquad.lua` (the folder is **Config**, not
   Scripts) and paste your server token. The token is shown only once: squadron page > DCS servers > Manage servers > Add.
3. Start the server and a multiplayer mission. Look for `FLIGHTSQUAD ... hook ativo` in `dcs.log`.
4. The squadron page shows the server as **Online** within about 30 s.

Requirements: Windows 10/11 (uses the `curl.exe` that ships with Windows) and a server token.

Use **one token per server** (Add server button): two servers sharing a token are rejected.

## Configuration (`Config\FlightSquad.lua`)

| Key | Default | Meaning |
|---|---|---|
| `token` | - | Server token (`fsq_...`). |
| `url` | site ingest URL | Must be `https`. |
| `interval` | `15` | Seconds between sends (minimum 10). |
| `skip_server_player` | `true` | Dedicated server: do not count the server's own "player". |
| `hide_commands` | `true` | `-fsq` commands (and link codes) are hidden from the public chat; set `false` to show them. |
| `language` | `auto` | Optional. Language of the in-game chat messages: `auto` uses each pilot's language from their site profile (English if not linked); `pt`, `en`, `es` or `ru` forces one language for everyone. |
| `slot_lock` | `true` | Advanced, not in the setup menu. During an ATO mission on this server, pilots can only take their own slot; `false` turns it off. |
| `slot_lock_exempt` | `{}` | UCIDs that may always take any slot. |
| `slot_kick` | `true` | While the slot lock is on, a pilot already sitting in a slot that is not theirs is moved to spectators; `false` leaves them there. |

## What it does

- Every `interval` seconds it sends status, players and events over HTTPS. A hidden PowerShell helper (opened once
  when the mission loads) does the POST with `curl.exe`; the hook only writes files, so the simulation is never blocked.
- The hook only acts on the DCS that hosts the server: on a PC that is just a client it stays silent.
- Pilots link their account in the in-game chat: `-fsq link CODE`, `-fsq status`, `-fsq unlink`, `-fsq help`.
  The hook answers only to the pilot who typed it. On join, it shows the link status automatically.
  With `hide_commands` on (default), other players do not see the `-fsq` commands in the chat.
- **Slot lock** (ATO missions): the pilot must have checked in on the site, linked the DCS account and enter their own
  slot. The slot is matched by the unit's **PILOT** field in the mission editor (`MANILA 1-1`); the CALLSIGN does not count.
  In multicrew aircraft each pilot only gets the seat of their check-in (pilot, second seat, or the rest of the crew).
  Combined Arms (vehicles and commander) is locked too: only UCIDs in `slot_lock_exempt` may join. Spectators are never blocked. With no recent rules, an error or the site down, nothing is blocked.
- Day/night flight hours (sunrise/sunset per map, approximate), in-flight refueling contacts, Combined Arms hours and
  K/D with friendly-fire separation.
- Token and logs stay on your PC: `Config\FlightSquad.lua` and `Logs\FlightSquad\` (the token is not on a command line).
- Hook log lines: `dcs.log`, filter `FLIGHTSQUAD`.

## Working with other DCS mods and scripts

Each hook registers its own DCS callbacks and this one keeps everything in local variables, so it normally coexists
with SRS, Tacview, LotATC, DCSServerBot and others. Things to know:

- If another tool also blocks slots, either one can stop a pilot. Set `slot_lock = false` to leave slots to the other tool.
- It needs a hidden PowerShell process; very strict antivirus rules that block PowerShell would stop the sending
  (the hook logs a warning).
- It adds a small listener to the mission scripting environment for refueling contacts. It does not edit
  `MissionScripting.lua`.

Not yet tested together with other mods; reports are welcome in the issues.

## Safety

The hook never changes the match and never takes the server down: every call is protected. Anything that fails is logged
and skipped. There is no self-update on purpose: code that runs inside your server should only change when you decide.

## License

MIT, see [LICENSE](LICENSE).
