-- Copy to: Saved Games\DCS\Config\FlightSquad.lua   (the folder is Config, not Scripts)
-- The token is shown only once, on your squadron page (DCS servers > Manage servers > Add).
-- Tip: tools\fsq-setup.ps1 creates this file for you.
return {
  token = "fsq_PASTE_YOUR_TOKEN_HERE",
  url = "https://flightsquad.net/api/public/dcs/ingest",
  interval = 15,              -- seconds between sends (minimum 10)
  skip_server_player = true,  -- dedicated server: do not count the server's own "player"
  language = "auto",          -- in-game chat messages: auto (each pilot's language on the site, English if unknown), pt, en, es or ru
  slot_lock = true,           -- advanced (the setup menu does not ask): during an ATO mission of this server, pilots can only take their own slot (false turns the lock off)
  slot_kick = true,           -- during the ATO slot lock, moves to spectators whoever already sits in a slot that is not theirs
  hide_commands = true,       -- keeps -fsq commands (and link codes) out of the public chat
  slot_lock_exempt = {},      -- UCIDs that may always take any slot, e.g. { "e57adfc9c4212f5fb66377c2b5dbb4cd" }
}
