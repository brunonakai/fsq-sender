-- Flight Squad: DCS server hook
-- Install at:   Saved Games\DCS\Scripts\Hooks\FlightSquadHook.lua
-- Configure at: Saved Games\DCS\Config\FlightSquad.lua  (see FlightSquad.example.lua)
--
-- What it does: every few seconds it sends the site (HTTPS, server token) the server status, the list of online players
-- (UCID, name, side, slot, aircraft) and the match events. Pilots link their account by typing "-fsq link CODE" in the
-- in-game chat. It never changes the match and never takes the server down: every call is protected.
-- Slot lock: from shortly before an ATO mission on this server until it ends, anyone who has not checked in on the site, or who tries to enter a
-- slot other than their own, is stopped from taking the aircraft (onPlayerTryChangeSlot); who already sits in a wrong slot is warned and moved to
-- spectators after 60 s (slot_kick). Fails open: with no recent
-- rules, nothing is blocked.
-- Sending: curl.exe (ships with Windows 10/11) in a long-lived hidden helper, so the simulation is never blocked.

local FSQ = {
  version = "fsq-hook 1.3.2",
  cfg = nil,
  instance = nil,      -- id of this DCS run; constant until DCS closes (the site uses it to tell two servers apart)
  helper = nil,        -- id of the current sender helper; changes whenever the helper is restarted
  seq_last = 0,
  pending = nil,       -- batch sent and not yet acknowledged { seq, events, sent_at_real }
  events = {},         -- new events not yet sent
  last_flush = -1000,
  unit_types = nil,    -- unitId -> aircraft type (built on demand, per mission)
  unit_types_mission = nil,
  out_dir = nil,
  slot_rules = nil,    -- slot rules received from the site { at, lock, by_ucid = { ucid = { [normalized] = { callsign, seats } } } }
  unit_names = nil,    -- unitId -> { normalized unit names } (per mission)
  unit_names_mission = nil,
  last_deny = {},      -- playerId -> os.time() of the last block notice
  refuel_mission = nil,        -- mission in which the refueling listener is already installed
  refuel_state = "server",     -- DCS Lua state that hosts the mission scripting environment
  last_refuel = {},            -- ucid -> real time of the last refueling contact
  last_refuel_poll = -1000,
  refuel_warn_at = -1000,
}

local MAX_EVENTS = 400
local RESPONSE_TIMEOUT = 40  -- real seconds without a reply: resend the same batch

local function log_info(msg) pcall(function() log.write("FLIGHTSQUAD", log.INFO, tostring(msg)) end) end
local function log_warn(msg) pcall(function() log.write("FLIGHTSQUAD", log.WARNING, tostring(msg)) end) end

local function iso_now() return os.date("!%Y-%m-%dT%H:%M:%SZ") end

-- Only the DCS that hosts the server may send. A PC that is just a client (or sitting in the menu) does nothing.
-- DCS.isServer() is true on a dedicated server and while hosting; if DCS cannot answer, behave as a host (fail open).
local function is_host()
  if type(DCS) ~= "table" or type(DCS.isServer) ~= "function" then return true end
  local ok, res = pcall(DCS.isServer)
  if not ok then return true end
  return res ~= false
end

-- Configuration ------------------------------------------------------------------------------------------------
local function load_config()
  local path = lfs.writedir() .. "Config\\FlightSquad.lua"
  local chunk = loadfile(path)
  if not chunk then return nil, "config file not found: " .. path end
  local ok, cfg = pcall(chunk)
  if not ok or type(cfg) ~= "table" then return nil, "invalid config" end
  if type(cfg.token) ~= "string" or not cfg.token:match("^fsq_%x+$") then return nil, "missing or invalid token" end
  cfg.url = cfg.url or "https://flightsquad.net/api/public/dcs/ingest"
  if not cfg.url:match("^https://") then return nil, "the URL must be https" end
  cfg.interval = math.max(10, tonumber(cfg.interval) or 15)
  if cfg.skip_server_player == nil then cfg.skip_server_player = true end
  if cfg.slot_lock == nil then cfg.slot_lock = true end
  if cfg.slot_kick == nil then cfg.slot_kick = true end   -- move to spectators who sits in a slot that is not theirs
  if cfg.hide_commands == nil then cfg.hide_commands = true end   -- keep -fsq commands (and link codes) out of the public chat
  local ex = {}
  for _, u in ipairs(type(cfg.slot_lock_exempt) == "table" and cfg.slot_lock_exempt or {}) do ex[tostring(u)] = true end
  cfg.slot_lock_exempt = ex
  -- chat language: "auto" (default) = each pilot's language on the site, English for unlinked/unknown pilots; "pt" | "en" | "es" | "ru" = always that one
  cfg.language = tostring(cfg.language or "auto"):lower()
  if not (cfg.language == "auto" or cfg.language == "pt" or cfg.language == "en" or cfg.language == "es" or cfg.language == "ru") then
    log_warn("language invalida em FlightSquad.lua (" .. cfg.language .. "), usando auto")
    cfg.language = "auto"
  end
  return cfg
end

-- Work folder (request body, response and the header file that holds the token) -------------------------------------------
local function ensure_dir()
  local base = lfs.writedir() .. "Logs\\FlightSquad\\"
  lfs.mkdir(lfs.writedir() .. "Logs")
  lfs.mkdir(base)
  FSQ.out_dir = base
  local f = io.open(base .. "header.txt", "w")
  if f then
    f:write("Authorization: Bearer " .. FSQ.cfg.token .. "\nContent-Type: application/json\n")
    f:close()
  end
end

-- Aircraft and role of a slot: the player's slot is the unit id in the mission ("123", or "123_2" for multicrew).
-- Role: air (plane/helicopter), ground (Combined Arms vehicle), commander (commander/observer/JTAC: slot without a
-- numeric id) or nil (spectator, no slot). A unit the hook cannot find in the mission gets no role (the site treats it as air).
local ROLE_KINDS = { plane = "air", helicopter = "air", vehicle = "ground" }

local function build_unit_types()
  local types, roles = {}, {}
  local ok, mission = pcall(DCS.getCurrentMission)
  if ok and mission and mission.mission and mission.mission.coalition then
    for _, coal in pairs(mission.mission.coalition) do
      for _, country in pairs(coal.country or {}) do
        for kind, role in pairs(ROLE_KINDS) do
          for _, group in pairs((country[kind] or {}).group or {}) do
            for _, unit in pairs(group.units or {}) do
              if unit.unitId then
                local id = tonumber(unit.unitId)
                types[id] = unit.type
                roles[id] = role
              end
            end
          end
        end
      end
    end
  end
  return types, roles
end

local function load_unit_types()
  local ok, name = pcall(DCS.getMissionName)
  name = ok and name or ""
  if FSQ.unit_types == nil or FSQ.unit_types_mission ~= name then
    FSQ.unit_types, FSQ.unit_roles = build_unit_types()
    FSQ.unit_types_mission = name
  end
end

local function aircraft_of(slot)
  if not slot or slot == "" then return "" end
  load_unit_types()
  local id = tonumber(tostring(slot):match("^(%d+)"))
  return (id and FSQ.unit_types[id]) or ""
end

local function role_of(slot)
  if not slot or slot == "" then return nil end
  local id = tonumber(tostring(slot):match("^(%d+)"))
  if not id then return "commander" end
  load_unit_types()
  return FSQ.unit_roles[id]
end

-- Unit names (the PILOT field of the mission editor), matched against the slot name in the ATO ignoring case, spaces and
-- symbols ("Viper 1-1" = "Viper11"). The DCS CALLSIGN does not count: a unit named after one slot could carry the callsign of another.
local function norm(text) return (tostring(text or ""):lower():gsub("[^%w]", "")) end

local function build_unit_names()
  local map = {}
  local ok, mission = pcall(DCS.getCurrentMission)
  if ok and mission and mission.mission and mission.mission.coalition then
    for _, coal in pairs(mission.mission.coalition) do
      for _, country in pairs(coal.country or {}) do
        for _, kind in ipairs({ "plane", "helicopter" }) do
          for _, group in pairs((country[kind] or {}).group or {}) do
            for _, unit in pairs(group.units or {}) do
              if unit.unitId then
                local name = norm(unit.name)
                map[tonumber(unit.unitId)] = name ~= "" and { [name] = true } or {}
              end
            end
          end
        end
      end
    end
  end
  return map
end

local function names_of_unit(id)
  local ok, name = pcall(DCS.getMissionName)
  name = ok and name or ""
  if FSQ.unit_names == nil or FSQ.unit_names_mission ~= name then
    FSQ.unit_names = build_unit_names()
    FSQ.unit_names_mission = name
  end
  return FSQ.unit_names[id] or {}
end

-- Online players ---------------------------------------------------------------------------------------------
local function info(id, key)
  local ok, v = pcall(net.get_player_info, id, key)
  if ok then return v end
  return nil
end

local function snapshot_players()
  local list = {}
  local ok, ids = pcall(net.get_player_list)
  if not ok or type(ids) ~= "table" then return list end
  local server_id = nil
  if FSQ.cfg.skip_server_player then
    local ok2, sid = pcall(net.get_server_id)
    if ok2 then server_id = sid end
  end
  for _, id in ipairs(ids) do
    local ucid = info(id, "ucid")
    if ucid and ucid ~= "" and id ~= server_id then
      local slot = info(id, "slot")
      slot = (slot and slot ~= "") and tostring(slot) or nil
      list[#list + 1] = {
        ucid = ucid,
        name = info(id, "name") or "",
        side = info(id, "side") or 0,
        slot = slot or "",
        aircraft = aircraft_of(slot),
        role = role_of(slot),
        _id = id,
      }
    end
  end
  return list
end

-- When the loaded mission starts on the map clock ("YYYY-MM-DDTHH:MM"), as set in the mission editor; "" if DCS does
-- not say. The site compares it with the in-game time of the ATO.
local function game_start()
  local ok, res = pcall(function()
    local ms = DCS.getCurrentMission().mission
    local t = math.floor(ms.start_time % 86400)
    return string.format("%04d-%02d-%02dT%02d:%02d", ms.date.Year, ms.date.Month, ms.date.Day,
      math.floor(t / 3600), math.floor(t % 3600 / 60))
  end)
  return ok and res or ""
end

local function server_status(players)
  local mission, theater = "", ""
  pcall(function() mission = DCS.getMissionName() or "" end)
  pcall(function()
    local m = DCS.getCurrentMission()
    theater = (m and m.mission and m.mission.theatre) or ""
  end)
  local paused = false
  pcall(function() paused = DCS.getPause() and true or false end)
  return { mission = mission, theater = theater, paused = paused, version = FSQ.version, game_start = game_start() }
end


-- Mission time of day and sunrise/sunset --------------------------------------------------------------------
-- The mission clock is the map's local time. The positions and time zones below are approximate (error up to about 1 h).
local THEATERS = {
  Caucasus = { 42.0, 43.0, 4 }, PersianGulf = { 25.5, 55.5, 4 }, Nevada = { 36.5, -115.5, -8 },
  Normandy = { 49.5, 0.0, 1 }, TheChannel = { 51.0, 1.5, 1 }, Syria = { 34.5, 37.0, 3 },
  MarianaIslands = { 14.5, 145.0, 10 }, SouthAtlantic = { -51.5, -59.0, -3 }, Sinai = { 30.0, 33.0, 2 },
  Kola = { 68.5, 33.0, 3 }, Afghanistan = { 34.0, 66.0, 4.5 }, Iraq = { 33.0, 44.0, 3 }, GermanyCW = { 50.5, 10.0, 1 },
}
local MONTH_DAYS = { 31, 28, 31, 30, 31, 30, 31, 31, 30, 31, 30, 31 }

local function day_of_year(year, month, day)
  local n = day
  for m = 1, month - 1 do
    n = n + MONTH_DAYS[m]
    if m == 2 and (year % 4 == 0 and (year % 100 ~= 0 or year % 400 == 0)) then n = n + 1 end
  end
  return n
end

-- Sunrise and sunset in seconds of the map's local clock (sunset is always greater than sunrise and may exceed 86400).
local function sun_times(lat, lon, tz, yday)
  local rad = math.pi / 180
  local g = 2 * math.pi / 365 * (yday - 1)
  local eq = 229.18 * (0.000075 + 0.001868 * math.cos(g) - 0.032077 * math.sin(g) - 0.014615 * math.cos(2 * g) - 0.040849 * math.sin(2 * g))
  local decl = 0.006918 - 0.399912 * math.cos(g) + 0.070257 * math.sin(g) - 0.006758 * math.cos(2 * g)
    + 0.000907 * math.sin(2 * g) - 0.002697 * math.cos(3 * g) + 0.00148 * math.sin(3 * g)
  local c = math.cos(90.833 * rad) / (math.cos(lat * rad) * math.cos(decl)) - math.tan(lat * rad) * math.tan(decl)
  if c >= 1 then return 0, 0 end           -- night all day
  if c <= -1 then return 0, 86400 end      -- day all day
  local ha = math.acos(c) / rad
  local rise = ((720 - 4 * (lon + ha) - eq + tz * 60) * 60) % 86400
  local set = ((720 - 4 * (lon - ha) - eq + tz * 60) * 60) % 86400
  if set <= rise then set = set + 86400 end
  return math.floor(rise), math.floor(set)
end

-- { tod, sunrise, sunset } of the mission right now; nil if DCS does not report the clock (the site then does not classify the flight).
local function day_info()
  local ok, res = pcall(function()
    local m = DCS.getCurrentMission()
    local ms = m and m.mission
    if not ms or not ms.start_time or type(ms.date) ~= "table" then return nil end
    local t = ms.start_time + (DCS.getModelTime and DCS.getModelTime() or 0)
    local d = math.floor(t / 86400)
    local yday = day_of_year(ms.date.Year, ms.date.Month, ms.date.Day) + d
    local out = { tod = math.floor(t % 86400) }
    local th = THEATERS[tostring(ms.theatre)]
    if th then out.sunrise, out.sunset = sun_times(th[1], th[2], th[3], ((yday - 1) % 365) + 1) end
    return out
  end)
  return ok and res or nil
end

-- Events -------------------------------------------------------------------------------------------------------
local function push_event(ev)
  ev.t = ev.t or iso_now()
  FSQ.events[#FSQ.events + 1] = ev
  if #FSQ.events > MAX_EVENTS then table.remove(FSQ.events, 1) end
end

local function ucid_of_player(id) return id and info(id, "ucid") or nil end

-- Sending through a long-lived helper process ---------------------------------------------------------------------
-- Opening a process for every send (os.execute) freezes the simulation for a moment. So the hook opens a hidden
-- PowerShell (sender.ps1) ONCE; it watches body.json and does the POST with curl.exe, while the hook only writes files.
local SENDER_PS1 = [==[
param([string]$Dir, [string]$Session, [string]$Url)
$last = [datetime]::MinValue
while ($true) {
  $s = Get-Content -LiteralPath (Join-Path $Dir 'session.txt') -ErrorAction SilentlyContinue
  if ($s -ne $Session) { break }
  $body = Join-Path $Dir 'body.json'
  if (Test-Path -LiteralPath $body) {
    $t = (Get-Item -LiteralPath $body).LastWriteTimeUtc
    if (((Get-Date).ToUniversalTime() - $t).TotalMinutes -gt 10) { break }  # DCS closed: the helper exits
    if ($t -gt $last) {
      $last = $t
      $tmp = Join-Path $Dir 'response.tmp'
      & curl.exe -sS --max-time 20 -X POST -H ('@' + (Join-Path $Dir 'header.txt')) --data-binary ('@' + $body) -o $tmp $Url 2> (Join-Path $Dir 'curl.log')
      if (Test-Path -LiteralPath $tmp) { Move-Item -LiteralPath $tmp -Destination (Join-Path $Dir 'response.json') -Force }
    }
  }
  Start-Sleep -Milliseconds 500
}
]==]

local function write_file(path, text)
  local f = io.open(path, "wb")
  if not f then return false end
  f:write(text)
  f:close()
  return true
end

local function launch_sender()
  local dir = FSQ.out_dir
  local trimmed = dir:gsub("\\$", "")
  -- The helper has its own id: restarting it must NOT change FSQ.instance, or the site would see "another server".
  FSQ.helper = tostring(os.time()) .. tostring(math.random(1000, 9999))
  write_file(dir .. "session.txt", FSQ.helper)
  write_file(dir .. "sender.ps1", SENDER_PS1)
  -- launch.bat only starts the sender in another hidden process (Start-Process) and exits at once, so no cmd window stays
  -- open (on Windows 11 with Windows Terminal it showed up minimized for as long as the sender ran).
  local args = "-NoProfile -ExecutionPolicy Bypass -File \\\"" .. dir .. "sender.ps1\\\" -Dir \\\"" .. trimmed
    .. "\\\" -Session " .. FSQ.helper .. " -Url \\\"" .. FSQ.cfg.url .. "\\\""
  write_file(dir .. "launch.bat", "@echo off\r\npowershell -NoProfile -ExecutionPolicy Bypass -Command Start-Process -WindowStyle Hidden"
    .. " -FilePath powershell -ArgumentList '" .. args .. "'\r\n")
  local ok, code = pcall(os.execute, 'start "" /B cmd /c ""' .. dir .. 'launch.bat""')
  FSQ.sender_launched_at = os.time()
  log_info("send helper started ok=" .. tostring(ok) .. " code=" .. tostring(code) .. " helper=" .. FSQ.helper)
end

-- Sending ---------------------------------------------------------------------------------------------------------

local function next_seq()
  local s = os.time() * 1000
  if s <= FSQ.seq_last then s = FSQ.seq_last + 1 end
  FSQ.seq_last = s
  return s
end

local function send_batch(players, now_real)
  local batch = FSQ.pending
  if not batch then
    batch = { seq = next_seq(), events = FSQ.events }
    FSQ.events = {}
  end
  batch.sent_at_real = now_real
  local payload = { seq = batch.seq, session = FSQ.instance, sent_at = iso_now(), status = server_status(players) }
  local out_players = {}
  for i, p in ipairs(players) do
    out_players[i] = { ucid = p.ucid, name = p.name, side = p.side, slot = p.slot, aircraft = p.aircraft, role = p.role }
  end
  -- empty lists are omitted (Lua would serialize {} as an object)
  if #out_players > 0 then payload.players = out_players end
  if #batch.events > 0 then payload.events = batch.events end
  local ok, body = pcall(net.lua2json, payload)
  if not ok then log_warn("failed to build the JSON: " .. tostring(body)); return end
  local dir = FSQ.out_dir
  os.remove(dir .. "response.json")
  FSQ.pending = batch
  -- write to a temp file and rename: the helper never reads a half-written body.json
  local tmp = dir .. "body.tmp"
  if not write_file(tmp, body) then log_warn("could not write the batch"); FSQ.pending = nil; return end
  os.remove(dir .. "body.json")
  if not os.rename(tmp, dir .. "body.json") then log_warn("could not rename the batch") end
end

-- Chat messages in 4 languages ---------------------------------------------------------------------------------
local MSG = {
  pt = {
    linked     = "Flight Squad: sua conta DCS está vinculada ao piloto %s.",
    not_linked = "Flight Squad: sua conta DCS NÃO está vinculada. Gere um código no site (Configurações > FSQ Sender > Vincular conta DCS) e digite -fsq link CODIGO.",
    unlinked   = "Flight Squad: conta DCS desvinculada.",
    unlink_none = "Flight Squad: sua conta DCS não estava vinculada.",
    link_ok    = "Conta vinculada ao piloto %s. Bons voos!",
    ucid_taken = "Este DCS já está vinculado a outro piloto do site.",
    bad_code   = "Código inválido ou expirado. Gere um novo em Configurações > FSQ Sender > Vincular conta DCS.",
    help       = "Flight Squad: -fsq link CODIGO (vincula sua conta DCS ao site), -fsq status (vê o vínculo), -fsq unlink (desvincula).",
    unknown_cmd = "Flight Squad: comando não reconhecido. Digite -fsq help.",
    briefing   = "ATO %s: sua vaga é %s.",
    brief_game = "Decolagem %s no jogo (%sZ).",
    brief_zulu = "Decolagem %sZ.",
    outdated   = "Flight Squad (aviso para administradores): o FSQ Sender deste servidor está desatualizado (instalado %s, atual %s). Atualize o hook.",
    dup_token   = "Flight Squad (aviso para administradores): este servidor usa um token que outro servidor já está usando, e os dados dele NÃO estão sendo enviados. No site, em Configurações > FSQ Sender, gere um token novo para este servidor; depois rode irm https://flightsquad.net/fsq | iex para colar o token e reinicie o DCS.",
    not_recording = "Este servidor NÃO está gravando: o esquadrão tem mais servidores do que o plano permite, e só os mais antigos gravam. Voos, estatísticas e o vínculo da conta DCS não funcionam aqui. Um plano Squad Pro maior libera mais servidores.",
    bad_token  = "O site recusou o token deste servidor, e nada está sendo gravado. Administrador: gere um token novo em Configurações > FSQ Sender, atualize-o no servidor e reinicie o DCS.",
    site_refused = "O site recusou os dados deste servidor (%s). Tente de novo em instantes.",
    token_busy = "Este servidor usa um token que outro servidor já está usando, e os dados dele não estão sendo gravados. Se o DCS acabou de reiniciar, espere 1 minuto; se continuar, avise um administrador do esquadrão.",
    no_answer  = "O site ainda não respondeu. Seu comando está guardado e será respondido quando a conexão voltar.",
    kick_warn  = "Flight Squad: Atenção: você está numa vaga que não é sua. Em %d segundos será movido para espectador.",
    kicked     = "Flight Squad: Você foi movido para espectador: essa vaga não era sua no ATO.",
    no_checkin = "Flight Squad: vagas travadas para uma missão ATO. Faça check-in na sua vaga no site (e vincule sua conta com -fsq link) para entrar.",
    your_slot  = "Flight Squad: sua vaga no ATO é %s. Entre nela.",
    seat_pilot = "piloto",
    seat_second = "copiloto / 2º assento",
    seat_crew  = "tripulação",
  },
  en = {
    linked     = "Flight Squad: your DCS account is linked to pilot %s.",
    not_linked = "Flight Squad: your DCS account is NOT linked. Generate a code on the site (Settings > FSQ Sender > Link DCS account) and type -fsq link CODE.",
    unlinked   = "Flight Squad: DCS account unlinked.",
    unlink_none = "Flight Squad: your DCS account was not linked.",
    link_ok    = "Account linked to pilot %s. Good flights!",
    ucid_taken = "This DCS account is already linked to another pilot on the site.",
    bad_code   = "Invalid or expired code. Generate a new one in Settings > FSQ Sender > Link DCS account.",
    help       = "Flight Squad: -fsq link CODE (links your DCS account to the site), -fsq status (shows the link), -fsq unlink (removes it).",
    unknown_cmd = "Flight Squad: unknown command. Type -fsq help.",
    briefing   = "ATO %s: your slot is %s.",
    brief_game = "Takeoff %s in game (%sZ).",
    brief_zulu = "Takeoff %sZ.",
    outdated   = "Flight Squad (notice for administrators): this server's FSQ Sender is out of date (installed %s, current %s). Update the hook.",
    dup_token   = "Flight Squad (notice for administrators): this server uses a token that another server is already using, and its data is NOT being sent. On the site, in Settings > FSQ Sender, create a new token for this server; then run irm https://flightsquad.net/fsq | iex to paste the token and restart DCS.",
    not_recording = "This server is NOT recording: the squadron has more servers than its plan allows, and only the oldest ones record. Flights, statistics and DCS account linking do not work here. A bigger Squad Pro plan allows more servers.",
    bad_token  = "The site refused this server's token, and nothing is being recorded. Administrator: create a new token in Settings > FSQ Sender, update it on the server and restart DCS.",
    site_refused = "The site refused this server's data (%s). Try again in a moment.",
    token_busy = "This server uses a token that another server is already using, and its data is not being recorded. If DCS has just restarted, wait 1 minute; if it continues, tell a squadron administrator.",
    no_answer  = "The site has not answered yet. Your command is saved and will be answered when the connection is back.",
    kick_warn  = "Flight Squad: Warning: you are in a slot that is not yours. In %d seconds you will be moved to spectators.",
    kicked     = "Flight Squad: You were moved to spectators: that slot was not yours in the ATO.",
    no_checkin = "Flight Squad: slots are locked for an ATO mission. Check in to your slot on the site (and link your account with -fsq link) to join.",
    your_slot  = "Flight Squad: your slot in the ATO is %s. Join it.",
    seat_pilot = "pilot",
    seat_second = "copilot / 2nd seat",
    seat_crew  = "crew",
  },
  es = {
    linked     = "Flight Squad: tu cuenta DCS está vinculada al piloto %s.",
    not_linked = "Flight Squad: tu cuenta DCS NO está vinculada. Genera un código en el sitio (Configuración > FSQ Sender > Vincular cuenta DCS) y escribe -fsq link CODIGO.",
    unlinked   = "Flight Squad: cuenta DCS desvinculada.",
    unlink_none = "Flight Squad: tu cuenta DCS no estaba vinculada.",
    link_ok    = "Cuenta vinculada al piloto %s. ¡Buenos vuelos!",
    ucid_taken = "Esta cuenta DCS ya está vinculada a otro piloto del sitio.",
    bad_code   = "Código no válido o caducado. Genera uno nuevo en Configuración > FSQ Sender > Vincular cuenta DCS.",
    help       = "Flight Squad: -fsq link CODIGO (vincula tu cuenta DCS al sitio), -fsq status (ve el vínculo), -fsq unlink (lo quita).",
    unknown_cmd = "Flight Squad: comando no reconocido. Escribe -fsq help.",
    briefing   = "ATO %s: tu plaza es %s.",
    brief_game = "Despegue %s en el juego (%sZ).",
    brief_zulu = "Despegue %sZ.",
    outdated   = "Flight Squad (aviso para administradores): el FSQ Sender de este servidor está desactualizado (instalado %s, actual %s). Actualiza el hook.",
    dup_token   = "Flight Squad (aviso para administradores): este servidor usa un token que otro servidor ya está usando, y sus datos NO se están enviando. En el sitio, en Configuración > FSQ Sender, crea un token nuevo para este servidor; luego ejecuta irm https://flightsquad.net/fsq | iex para pegar el token y reinicia DCS.",
    not_recording = "Este servidor NO está grabando: el escuadrón tiene más servidores de los que permite su plan, y solo graban los más antiguos. Los vuelos, las estadísticas y la vinculación de la cuenta DCS no funcionan aquí. Un plan Squad Pro mayor permite más servidores.",
    bad_token  = "El sitio rechazó el token de este servidor y no se está grabando nada. Administrador: crea un token nuevo en Configuración > FSQ Sender, actualízalo en el servidor y reinicia DCS.",
    site_refused = "El sitio rechazó los datos de este servidor (%s). Inténtalo de nuevo en unos instantes.",
    token_busy = "Este servidor usa un token que otro servidor ya está usando, y sus datos no se están grabando. Si DCS acaba de reiniciarse, espera 1 minuto; si continúa, avisa a un administrador del escuadrón.",
    no_answer  = "El sitio aún no ha respondido. Tu comando está guardado y se responderá cuando vuelva la conexión.",
    kick_warn  = "Flight Squad: Atención: estás en una plaza que no es tuya. En %d segundos pasarás a espectador.",
    kicked     = "Flight Squad: Has pasado a espectador: esa plaza no era tuya en el ATO.",
    no_checkin = "Flight Squad: plazas bloqueadas para una misión ATO. Haz check-in en tu plaza en el sitio (y vincula tu cuenta con -fsq link) para entrar.",
    your_slot  = "Flight Squad: tu plaza en el ATO es %s. Entra en ella.",
    seat_pilot = "piloto",
    seat_second = "copiloto / 2.º asiento",
    seat_crew  = "tripulación",
  },
  ru = {
    linked     = "Flight Squad: ваш аккаунт DCS привязан к пилоту %s.",
    not_linked = "Flight Squad: ваш аккаунт DCS НЕ привязан. Создайте код на сайте (Настройки > FSQ Sender > Привязать аккаунт DCS) и введите -fsq link КОД.",
    unlinked   = "Flight Squad: аккаунт DCS отвязан.",
    unlink_none = "Flight Squad: ваш аккаунт DCS не был привязан.",
    link_ok    = "Аккаунт привязан к пилоту %s. Удачных полётов!",
    ucid_taken = "Этот аккаунт DCS уже привязан к другому пилоту на сайте.",
    bad_code   = "Неверный или просроченный код. Создайте новый в Настройки > FSQ Sender > Привязать аккаунт DCS.",
    help       = "Flight Squad: -fsq link КОД (привязать аккаунт DCS к сайту), -fsq status (показать привязку), -fsq unlink (отвязать).",
    unknown_cmd = "Flight Squad: неизвестная команда. Введите -fsq help.",
    briefing   = "ATO %s: ваше место %s.",
    brief_game = "Взлёт %s по игре (%sZ).",
    brief_zulu = "Взлёт %sZ.",
    outdated   = "Flight Squad (уведомление для администраторов): FSQ Sender этого сервера устарел (установлен %s, актуален %s). Обновите хук.",
    dup_token   = "Flight Squad (уведомление для администраторов): этот сервер использует токен, который уже использует другой сервер, и его данные НЕ отправляются. На сайте в Настройки > FSQ Sender создайте новый токен для этого сервера, затем запустите irm https://flightsquad.net/fsq | iex, чтобы вставить токен, и перезапустите DCS.",
    not_recording = "Этот сервер НЕ ведёт запись: у эскадрильи больше серверов, чем позволяет её план, и запись ведут только самые старые. Полёты, статистика и привязка аккаунта DCS здесь не работают. Более высокий план Squad Pro позволяет больше серверов.",
    bad_token  = "Сайт отклонил токен этого сервера, запись не ведётся. Администратор: создайте новый токен в Настройки > FSQ Sender, обновите его на сервере и перезапустите DCS.",
    site_refused = "Сайт отклонил данные этого сервера (%s). Повторите попытку через некоторое время.",
    token_busy = "Этот сервер использует токен, который уже использует другой сервер, и его данные не записываются. Если DCS только что перезапустился, подождите 1 минуту; если это не пройдёт, сообщите администратору эскадрильи.",
    no_answer  = "Сайт пока не ответил. Ваша команда сохранена, ответ придёт, когда связь восстановится.",
    kick_warn  = "Flight Squad: Внимание: вы заняли чужой слот. Через %d секунд вы будете переведены в зрители.",
    kicked     = "Flight Squad: Вы переведены в зрители: этот слот в ATO не ваш.",
    no_checkin = "Flight Squad: слоты заблокированы для миссии ATO. Отметьтесь на своём слоте на сайте (и привяжите аккаунт командой -fsq link), чтобы войти.",
    your_slot  = "Flight Squad: ваш слот в ATO — %s. Займите его.",
    seat_pilot = "пилот",
    seat_second = "второй пилот / 2-е место",
    seat_crew  = "экипаж",
  },
}

local LANGS = { pt = true, en = true, es = true, ru = true }
FSQ.lang_by_ucid = FSQ.lang_by_ucid or {}   -- ucid -> language reported by the site (links and slots)
local function note_lang(ucid, lang)
  if ucid and LANGS[lang] then FSQ.lang_by_ucid[ucid] = lang end
end
local function lang_of(ucid)
  local cl = FSQ.cfg and FSQ.cfg.language or "auto"
  if cl ~= "auto" then return cl end
  return FSQ.lang_by_ucid[ucid] or "en"
end
local function msg(ucid, key, ...)
  local t = MSG[lang_of(ucid)] or MSG.en
  return string.format(t[key] or MSG.en[key], ...)
end

local function tell(player_id, text)
  pcall(net.send_chat_to, "[Flight Squad] " .. text, player_id)
end

-- The pilot's slot in the next ATO of this server, sent by the site with the status answer: "#0007, slot, takeoff".
local function briefing_text(ucid, b)
  local text = msg(ucid, "briefing", (tostring(b.ato or "") ~= "" and "#" .. tostring(b.ato) or ""), tostring(b.slot or ""))
  local zulu, game = tostring(b.zulu or ""), tostring(b.game or "")
  if zulu == "" then return text end
  if game ~= "" then return text .. " " .. msg(ucid, "brief_game", game, zulu) end
  return text .. " " .. msg(ucid, "brief_zulu", zulu)
end

local function player_id_of_ucid(ucid)
  local ok, ids = pcall(net.get_player_list)
  if ok and type(ids) == "table" then
    for _, id in ipairs(ids) do if info(id, "ucid") == ucid then return id end end
  end
  return nil
end

local function read_response()
  local f = io.open(FSQ.out_dir .. "response.json", "rb")
  if not f then return nil end
  local text = f:read("*a")
  f:close()
  if not text or text == "" then return nil end
  local ok, data = pcall(net.json2lua, text)
  if not ok or type(data) ~= "table" then return nil end
  return data
end

-- Position in the aircraft: "804" is the pilot (0), "804_2" the second seat (1), "804_3" and up the rest of the crew (2).
-- From the third seat on DCS and the ATO do not always list the crew in the same order (C-130J loadmaster), so those seats
-- count as one group: a gunner may take either gun, but not the pilot's or the copilot's seat.
local SEAT_LABEL = { [0] = "seat_pilot", [1] = "seat_second", [2] = "seat_crew" }
local function seat_group(seat) return math.min(seat, 2) end
local function seat_of_slot(slot) return seat_group((tonumber(tostring(slot):match("^%d+_(%d+)$")) or 1) - 1) end

-- Slot rules from the site (part of every reply). Without a "slots" field there are no rules: nothing is blocked.
local RULES_MAX_AGE = 120
local function store_slot_rules(rules)
  if type(rules) ~= "table" then FSQ.slot_rules = nil; return end
  local by_ucid = {}
  for _, e in ipairs(type(rules.slots) == "table" and rules.slots or {}) do
    if type(e) == "table" and e.ucid and e.callsign then
      note_lang(e.ucid, e.lang)
      by_ucid[e.ucid] = by_ucid[e.ucid] or {}
      local key, seat = norm(e.callsign), tonumber(e.seat)
      local rule = by_ucid[e.ucid][key] or { callsign = tostring(e.callsign), seats = {} }
      by_ucid[e.ucid][key] = rule
      if seat then rule.seats[seat_group(seat)] = true else rule.seats = { [0] = true, true, true } end   -- no seat (older site): any
    end
  end
  FSQ.slot_rules = { at = os.time(), lock = rules.lock and true or false, by_ucid = by_ucid }
end

FSQ.dup_told = FSQ.dup_told or {}   -- ucid -> time of the last "duplicate token" notice
FSQ.status_asked = FSQ.status_asked or {}   -- ucid -> true while a typed -fsq status waits for its answer
FSQ.waiting = FSQ.waiting or {}   -- ucid -> os.time() of a typed command that has had no answer in the chat yet
FSQ.dup_hits = FSQ.dup_hits or 0     -- consecutive token_in_use refusals (a quick DCS restart gives only one)

-- The text that explains a refusal in the chat. plan_required = the squadron has more servers than its plan allows and this is not one of the oldest.
local function refusal_text(ucid, reason)
  if reason == "plan_required" then return msg(ucid, "not_recording") end
  if reason == "invalid_token" then return msg(ucid, "bad_token") end
  if reason == "token_in_use" then return msg(ucid, "token_busy") end
  return msg(ucid, "site_refused", tostring(reason))
end

-- A refused batch is dropped together with the commands in it, so whoever is waiting for an answer gets the reason instead.
-- Who only joined (automatic status) is told just when the server does not record because of the plan.
local function answer_refused(reason, events)
  local told = {}
  for _, e in ipairs(events or {}) do
    local typed = e.type == "link" or e.type == "unlink" or (e.type == "status" and FSQ.status_asked[e.ucid])
    if e.ucid and not told[e.ucid] and (typed or (e.type == "status" and reason == "plan_required")) then
      told[e.ucid] = true
      local pid = player_id_of_ucid(e.ucid)
      if pid then tell(pid, refusal_text(e.ucid, reason)) end
    end
  end
  for ucid in pairs(told) do FSQ.status_asked[ucid] = nil; FSQ.waiting[ucid] = nil end
end

-- Tells who typed a command that the site has not answered for a while (site or internet down), once per command. The command
-- stays in the batch and gets its real answer when the connection is back.
local NO_ANSWER = 30
local function tell_no_answer()
  for ucid, at in pairs(FSQ.waiting) do
    if os.time() - at >= NO_ANSWER then
      FSQ.waiting[ucid] = nil
      local pid = player_id_of_ucid(ucid)
      if pid then tell(pid, msg(ucid, "no_answer")) end
    end
  end
end

-- While the plan refuses this server, a command or a pilot joining does not wait for the 5 min pause: the site is asked again
-- (at most every 15 s), so the answer is always current and in the pilot's language.
local PLAN_RETRY = 15
local function ask_again_soon()
  if FSQ.refused == "plan_required" and FSQ.blocked_until then
    FSQ.blocked_until = math.min(FSQ.blocked_until, FSQ.refused_at + PLAN_RETRY)
  end
end

local function handle_response(data)
  if data.error then
    log_warn("the site rejected the batch: " .. tostring(data.error))
    if data.error == "invalid_token" or data.error == "plan_required" then
      FSQ.blocked_until = os.time() + 300  -- wait 5 min before trying again
      FSQ.refused, FSQ.refused_at = data.error, os.time()
    elseif data.error == "token_in_use" then
      -- another server is sending with this same token: one token per server
      log_warn("este token esta em uso por outro servidor; registre um token para cada servidor no site")
      FSQ.blocked_until = os.time() + 60
      FSQ.refused, FSQ.refused_at = data.error, os.time()
      if FSQ.pending then FSQ.pending.retry = true end  -- the old response.json must not be read again after the wait
      -- from the 2nd refusal in a row (a quick DCS restart gives only one) the site's list of administrators in this batch is told,
      -- at most once every 10 minutes each
      FSQ.dup_hits = FSQ.dup_hits + 1
      for _, ucid in ipairs(FSQ.dup_hits >= 2 and type(data.notify) == "table" and data.notify or {}) do
        if type(ucid) == "string" and (FSQ.status_asked[ucid] or os.time() - (FSQ.dup_told[ucid] or -1000000) > 600) then
          local pid = player_id_of_ucid(ucid)
          if pid then
            FSQ.dup_told[ucid] = os.time()
            FSQ.status_asked[ucid] = nil
            FSQ.waiting[ucid] = nil
            tell(pid, msg(ucid, "dup_token"))
          end
        end
      end
      -- everyone else who typed a command gets the short text (the command itself stays in the batch)
      for ucid in pairs(FSQ.waiting) do
        FSQ.waiting[ucid] = nil
        local pid = player_id_of_ucid(ucid)
        if pid then tell(pid, refusal_text(ucid, data.error)) end
      end
      return  -- keep the batch (and the chat commands in it): it is sent again after the wait
    end
    for _, r in ipairs(type(data.links) == "table" and data.links or {}) do note_lang(r.ucid, r.lang) end
    local events = FSQ.pending and FSQ.pending.events
    FSQ.pending = nil  -- batch rejected for good: do not resend
    answer_refused(data.error, events)
    return
  end
  FSQ.pending = nil
  FSQ.blocked_until = nil
  FSQ.refused = nil
  FSQ.dup_hits = 0
  store_slot_rules(data.slots)
  for _, r in ipairs(data.links or {}) do
    note_lang(r.ucid, r.lang)
    if r.ucid then FSQ.waiting[r.ucid] = nil end
    local pid = player_id_of_ucid(r.ucid)
    if pid then
      if r.kind == "status" then
        FSQ.status_asked[r.ucid] = nil
        if r.linked then tell(pid, msg(r.ucid, "linked", tostring(r.pilot or "")))
        else tell(pid, msg(r.ucid, "not_linked")) end
        if type(r.briefing) == "table" then tell(pid, briefing_text(r.ucid, r.briefing)) end
        -- the site only sets outdated for pilots who administer the squadron that owns this server
        if r.outdated and r.latest then
          tell(pid, msg(r.ucid, "outdated", (FSQ.version:match("(%d+%.%d+%.%d+)") or FSQ.version), tostring(r.latest)))
        end
      elseif r.kind == "unlink" then
        if r.ok then tell(pid, msg(r.ucid, "unlinked"))
        else tell(pid, msg(r.ucid, "unlink_none")) end
      elseif r.ok then
        tell(pid, msg(r.ucid, "link_ok", tostring(r.pilot or "")))
      elseif r.reason == "ucid_taken" then
        tell(pid, msg(r.ucid, "ucid_taken"))
      else
        tell(pid, msg(r.ucid, "bad_code"))
      end
    end
  end
end

-- Air-to-air refueling ---------------------------------------------------------------------------------------------
-- The server does not tell the hook about refueling; the event only exists inside the mission. The hook installs ONE
-- listener in the mission scripting environment (net.dostring_in) that only notes the name of a pilot who started
-- refueling IN FLIGHT; the hook reads that list every few seconds. The listener writes no files and opens no connections.
local SEP = string.char(31)
local REFUEL_INSTALL = [==[
if fsq_refuel_ready then return 'ok' end
if not world or not world.addEventHandler then return 'sem world' end
fsq_refuel = { q = {} }
local h = {}
function h:onEvent(e)
  pcall(function()
    if e.id == world.event.S_EVENT_REFUELING and e.initiator and e.initiator:inAir() then
      local n = e.initiator:getPlayerName()
      if n and n ~= '' and #fsq_refuel.q < 50 then fsq_refuel.q[#fsq_refuel.q + 1] = n end
    end
  end)
end
world.addEventHandler(h)
fsq_refuel_ready = true
return 'ok'
]==]
local REFUEL_TAKE = "local q = fsq_refuel and fsq_refuel.q or {}; if fsq_refuel then fsq_refuel.q = {} end; return table.concat(q, string.char(31))"

local function install_refuel_listener()
  local mission = ""
  pcall(function() mission = DCS.getMissionName() or "" end)
  if FSQ.refuel_mission == mission then return end
  -- on a server the mission scripting environment is "server"; "mission" is the local client's
  local tried = {}
  for _, state in ipairs({ "server", "mission" }) do
    local ok, res, good = pcall(net.dostring_in, state, REFUEL_INSTALL)
    -- dostring_in does not raise when the code fails: it returns the error text and good = false
    if ok and good ~= false and res == "ok" then
      FSQ.refuel_mission = mission
      FSQ.refuel_state = state
      log_info("ouvinte de reabastecimento instalado na missão " .. mission .. " (ambiente " .. state .. ")")
      return
    end
    tried[#tried + 1] = state .. ": ok=" .. tostring(ok) .. " good=" .. tostring(good) .. " res=" .. tostring(res)
  end
  if os.time() - FSQ.refuel_warn_at > 60 then   -- tries again on the next cycle; the warning is not repeated every 5 s
    FSQ.refuel_warn_at = os.time()
    log_warn("ouvinte de reabastecimento ainda não instalado (tenta de novo): " .. table.concat(tried, " | "))
  end
end

local function ucid_of_name(name)
  for _, id in ipairs(net.get_player_list() or {}) do
    if info(id, "name") == name then return ucid_of_player(id) end
  end
end

local REFUEL_GAP = 600   -- seconds without contact before a new refueling counts
local function poll_refuel(now_real)
  if now_real - FSQ.last_refuel_poll < 5 then return end
  FSQ.last_refuel_poll = now_real
  install_refuel_listener()
  if FSQ.refuel_mission == nil then return end
  local ok, res, good = pcall(net.dostring_in, FSQ.refuel_state, REFUEL_TAKE)
  if (not ok or good == false) and not FSQ.refuel_warned then
    FSQ.refuel_warned = true
    log_warn("leitura do reabastecimento falhou: ok=" .. tostring(ok) .. " good=" .. tostring(good) .. " res=" .. tostring(res))
  end
  if not ok or type(res) ~= "string" or res == "" then return end
  for name in (res .. SEP):gmatch("(.-)" .. SEP) do
    local ucid = name ~= "" and ucid_of_name(name) or nil
    if ucid and ucid ~= "" and now_real - (FSQ.last_refuel[ucid] or -100000) > REFUEL_GAP then   -- 10 min without contact ends a refueling
      FSQ.last_refuel[ucid] = now_real
      push_event({ type = "refuel", ucid = ucid })
      log_info("reabastecimento em voo contado: " .. name)
    elseif ucid and ucid ~= "" then
      FSQ.last_refuel[ucid] = now_real   -- sliding window: every contact postpones the end of the refueling
    elseif not ucid or ucid == "" then
      log_info("reabastecimento sem piloto conhecido: " .. name)
    end
  end
end

local function step(now_real)
  if not is_host() then return end
  poll_refuel(now_real)
  if FSQ.enforce_slots then
    local ok, err = pcall(FSQ.enforce_slots, now_real)
    if not ok then log_warn("erro ao conferir vagas: " .. tostring(err)) end
  end
  tell_no_answer()
  if FSQ.blocked_until and os.time() < FSQ.blocked_until then return end
  if FSQ.pending and FSQ.pending.retry then
    FSQ.pending.retry = nil
    -- the batch was refused before the site read it (token_in_use), so it is safe to add what happened meanwhile: a pilot who
    -- typed -fsq status or joined during the refusal is then in the batch the site sees (and can be told about the refusal)
    if #FSQ.events > 0 then
      for _, e in ipairs(FSQ.events) do FSQ.pending.events[#FSQ.pending.events + 1] = e end
      FSQ.events = {}
    end
    FSQ.last_flush = now_real
    send_batch(snapshot_players(), now_real)
    return
  end
  if FSQ.pending then
    local data = read_response()
    if data then
      handle_response(data)
    elseif now_real - FSQ.pending.sent_at_real > RESPONSE_TIMEOUT then
      log_warn("sem resposta do site; reenviando o mesmo lote")
      if os.time() - (FSQ.sender_launched_at or 0) > 120 then launch_sender() end  -- auxiliar parou: inicia outro
      send_batch(snapshot_players(), now_real)
      FSQ.last_flush = now_real
    end
    return
  end
  if now_real - FSQ.last_flush >= FSQ.cfg.interval then
    FSQ.last_flush = now_real
    send_batch(snapshot_players(), now_real)
  end
end

-- DCS callbacks -----------------------------------------------------------------------------------------------
local cb = {}

local function guarded(fn)
  return function(...)
    if not FSQ.cfg or not is_host() then return end
    local ok, err = pcall(fn, ...)
    if not ok then log_warn("erro: " .. tostring(err)) end
  end
end

cb.onSimulationFrame = guarded(function() step(DCS.getRealTime()) end)

-- In-game chat commands (prefix -fsq, case-insensitive):
--   -fsq link CODIGO | -fsq status | -fsq unlink | -fsq help
local function handle_chat(message, from, source)
  if type(message) ~= "string" then return end
  local cmd, arg = message:lower():match("^%s*%-fsq%s+(%a+)%s*(%w*)%s*$")
  if not cmd then return end
  -- A dedicated server calls onPlayerTrySendChat, other setups onChatMessage, and some both: answer each message once.
  local key = tostring(from) .. "|" .. message
  local now = os.time()
  local last = FSQ.last_chat
  if last and last.key == key and last.source ~= source and now - last.at <= 2 then return end
  FSQ.last_chat = { key = key, at = now, source = source }
  local pid = from
  local ucid = ucid_of_player(from)
  if cmd == "help" then
    tell(pid, msg(ucid, "help"))
    return
  end
  if not ucid or ucid == "" then log_warn("chat -fsq sem UCID para o jogador " .. tostring(from)); return end
  if FSQ.refused == "invalid_token" and FSQ.blocked_until and os.time() < FSQ.blocked_until and (cmd == "link" or cmd == "status" or cmd == "unlink") then
    tell(pid, refusal_text(ucid, FSQ.refused))   -- not asked again: repeated bad tokens get the IP blocked on the site
    return
  end
  if cmd == "link" and arg ~= "" then
    push_event({ type = "link", ucid = ucid, name = info(from, "name") or "", code = arg:upper() })
  elseif cmd == "status" then
    FSQ.status_asked[ucid] = true   -- an explicit -fsq status always gets the duplicate-token notice, even inside the 10 min window
    push_event({ type = "status", ucid = ucid })
  elseif cmd == "unlink" then
    push_event({ type = "unlink", ucid = ucid })
  else
    tell(pid, msg(ucid, "unknown_cmd"))
    return
  end
  FSQ.last_flush = -1000   -- send now, without waiting for the cycle
  if FSQ.refused == "token_in_use" and FSQ.blocked_until and os.time() < FSQ.blocked_until then
    tell(pid, refusal_text(ucid, FSQ.refused))   -- the batch waits up to 60 s: say why now
  else
    FSQ.waiting[ucid] = os.time()
  end
  ask_again_soon()
end
cb.onChatMessage = guarded(function(message, from) handle_chat(message, from, "chat") end)

-- Dedicated servers report chat through onPlayerTrySendChat(player, message, all). The -fsq commands are answered and, with
-- hide_commands on (default), dropped by returning "" so other players never see the link code. Any other message returns
-- nil: it and the other hooks (bots, moderation) are left alone.
cb.onPlayerTrySendChat = function(player_id, message, all)
  if FSQ.cfg and is_host() then
    local ok, err = pcall(handle_chat, message, player_id, "try")
    if not ok then log_warn("erro no chat: " .. tostring(err)) end
    if FSQ.cfg.hide_commands and type(message) == "string" and message:lower():match("^%s*%-fsq%f[%A]") then
      return ""
    end
  end
end

-- On joining the server the pilot gets, without typing anything, the same notice as -fsq status (linked or not).
cb.onPlayerStart = guarded(function(player_id)
  local ucid = ucid_of_player(player_id)
  if not ucid or ucid == "" then return end
  push_event({ type = "status", ucid = ucid })
  FSQ.last_flush = -1000
  ask_again_soon()
end)

-- Slot lock: aircraft and Combined Arms (vehicles, commander) are locked during an ATO with the lock; spectators pass. Any doubt lets the player through.
local function deny(player_id, text)
  local now = os.time()
  if (FSQ.last_deny[player_id] or 0) + 5 <= now then
    FSQ.last_deny[player_id] = now
    tell(player_id, text)
  end
  return false
end

-- Why this player may not be in this slot (chat text), or nil when they may. "seated" is the check of who already
-- sits there: it gives the benefit of the doubt when the unit's name cannot be read.
local function slot_refusal(player_id, slot_id, seated)
  if not FSQ.cfg.slot_lock then return end
  local rules = FSQ.slot_rules
  if not rules or not rules.lock or os.time() - rules.at > RULES_MAX_AGE then return end
  if slot_id == nil or tostring(slot_id) == "" then return end   -- spectators are never blocked
  local role = role_of(slot_id)
  if role == nil then return end   -- unknown slot: fail open
  -- Aircraft AND Combined Arms (vehicles, commander, observer) are locked while the ATO has the lock on.
  local unit_id = tonumber(tostring(slot_id):match("^(%d+)"))
  local ucid = info(player_id, "ucid")
  if not ucid or ucid == "" or FSQ.cfg.slot_lock_exempt[ucid] then return end
  local mine = rules.by_ucid[ucid]
  if not mine then
    if not seated then log_info("vaga barrada: sem check-in para o UCID do jogador " .. tostring(player_id)) end
    return msg(ucid, "no_checkin")
  end
  local found = {}
  for n in pairs(unit_id and names_of_unit(unit_id) or {}) do
    found[#found + 1] = n
    if mine[n] and mine[n].seats[seat_of_slot(slot_id)] then return end
  end
  if seated and #found == 0 then return end
  if not seated then log_info("vaga barrada: slot " .. tostring(slot_id) .. " nomes da unidade [" .. table.concat(found, ",") .. "]") end
  local callsigns = {}
  for _, rule in pairs(mine) do
    local all, one = rule.seats[0] and rule.seats[1] and rule.seats[2], nil
    for seat = 0, 2 do one = one or (rule.seats[seat] and msg(ucid, SEAT_LABEL[seat])) end
    callsigns[#callsigns + 1] = all and rule.callsign or rule.callsign .. " (" .. one .. ")"
  end
  return msg(ucid, "your_slot", table.concat(callsigns, ", "))
end

local function try_change_slot(player_id, side, slot_id)
  local text = slot_refusal(player_id, slot_id)
  if text then return deny(player_id, text) end
end

-- When the lock turns on, who is already seated in a wrong slot is warned and, after the grace time, moved to
-- spectators (not removed from the server). Checking in during the grace time keeps the seat.
local KICK_GRACE = 60
FSQ.kick_due = {}   -- playerId -> { slot, at }
FSQ.enforce_slots = function(now_real)
  if now_real - (FSQ.last_enforce or -1000) < 5 then return end
  FSQ.last_enforce = now_real
  if not FSQ.cfg.slot_kick then return end
  local due, seen = FSQ.kick_due, {}
  for _, id in ipairs(net.get_player_list() or {}) do
    local slot = info(id, "slot")
    local text = slot_refusal(id, slot, true)
    if text then
      seen[id] = true
      local ucid = ucid_of_player(id)
      if not due[id] or due[id].slot ~= slot then
        due[id] = { slot = slot, at = os.time() + KICK_GRACE }
        tell(id, text)
        tell(id, msg(ucid, "kick_warn", KICK_GRACE))
      elseif os.time() >= due[id].at then
        due[id] = nil
        log_info("jogador " .. tostring(id) .. " movido para espectador: vaga " .. tostring(slot))
        net.force_player_slot(id, 0, "")
        tell(id, msg(ucid, "kicked"))
      end
    end
  end
  for id in pairs(due) do if not seen[id] then due[id] = nil end end
end

-- Does not use guarded: the return value (false = block) must reach DCS. An error lets the player through.
cb.onPlayerTryChangeSlot = function(player_id, side, slot_id)
  if not FSQ.cfg or not is_host() then return end
  local ok, res = pcall(try_change_slot, player_id, side, slot_id)
  if not ok then log_warn("erro no bloqueio de vaga: " .. tostring(res)); return end
  return res
end

-- Game events carry the mission time of day (tod, sunrise, sunset): on takeoff it opens the flight; on the other
-- events it lets the site classify flights that start in the air (air start) as day or night.
local function with_day(ev)
  local di = day_info()
  if di then ev.tod, ev.sunrise, ev.sunset = di.tod, di.sunrise, di.sunset end
  return ev
end

-- Multicrew: DCS names a single player in takeoff, landing, crash and eject. The others in the same aircraft
-- (slot "unit_2", "unit_3"...) get the same event, so their flight opens and closes too.
local function seated_unit(slot) return tostring(slot or ""):match("^(%d+)") end

local function push_crew_event(name, player_id, unit_id, airdrome)
  FSQ.crew_events = FSQ.crew_events or { named = {}, mirrored = {} }
  local seen, now = FSQ.crew_events, os.time()
  local function recent(list, key) return now - (list[key] or -10) < 2 end
  local function send(ucid)
    push_event(with_day({ type = name, ucid = ucid, airdrome = airdrome }))
  end
  -- DCS may report the same event for another seat as well: that pilot keeps the copy already sent.
  local ucid = ucid_of_player(player_id)
  local key = name .. ":" .. tostring(ucid)
  if not recent(seen.mirrored, key) then
    seen.named[key] = now
    send(ucid)
  end
  local unit = seated_unit(unit_id) or seated_unit(info(player_id, "slot"))
  if not unit then return end
  for _, id in ipairs(net.get_player_list() or {}) do
    if id ~= player_id and seated_unit(info(id, "slot")) == unit then
      local other = ucid_of_player(id)
      local other_key = name .. ":" .. tostring(other)
      if other and other ~= "" and not recent(seen.named, other_key) and not recent(seen.mirrored, other_key) then
        seen.mirrored[other_key] = now
        send(other)
      end
    end
  end
end

cb.onGameEvent = guarded(function(name, a1, a2, a3, a4, a5, a6, a7)
  if name == "takeoff" or name == "landing" then
    push_crew_event(name, a1, a2, a3)
  elseif name == "kill" then
    push_event(with_day({ type = "kill", ucid = ucid_of_player(a1), killer_type = a2, killer_side = a3, victim_ucid = ucid_of_player(a4),
                          victim_type = a5, victim_side = a6, weapon = a7 }))
  elseif name == "crash" or name == "eject" then
    push_crew_event(name, a1, a2)
  elseif name == "pilot_death" or name == "self_kill" then
    push_event(with_day({ type = name, ucid = ucid_of_player(a1) }))
  end
end)

cb.onMissionLoadEnd = guarded(function() FSQ.unit_types = nil; FSQ.unit_names = nil; FSQ.refuel_mission = nil; FSQ.refuel_warned = nil end)

local function start()
  local cfg, err = load_config()
  if not cfg then
    log_warn("hook desativado: " .. tostring(err))
    return
  end
  FSQ.cfg = cfg
  FSQ.instance = tostring(os.time()) .. tostring(math.random(1000, 9999))
  ensure_dir()
  launch_sender()
  log_info("hook ativo, enviando para " .. cfg.url .. " a cada " .. cfg.interval .. " s (" .. FSQ.version .. ")")
end

local ok_start, err_start = pcall(start)
if not ok_start then log_warn("falha ao iniciar: " .. tostring(err_start)) end
DCS.setUserCallbacks(cb)
FSQ.cb = cb       -- for the simulated-DCS tests
return FSQ
