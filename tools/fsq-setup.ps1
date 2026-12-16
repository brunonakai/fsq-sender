<#
  Flight Squad - FSQ Sender setup (MIT license)

  Interactive helper for the DCS server hook: install/update, configure, status, uninstall.
  Works on Windows PowerShell 5.1 and PowerShell 7. This file is plain ASCII on purpose (safe to pipe to iex).

  One-liner:  irm https://flightsquad.net/fsq | iex
  Or:         irm https://raw.githubusercontent.com/brunonakai/fsq-sender/main/tools/fsq-setup.ps1 | iex
  From a clone: powershell -ExecutionPolicy Bypass -File tools\fsq-setup.ps1 [-Lang en|pt]
#>
[CmdletBinding()]
param([string]$Lang)

$ErrorActionPreference = 'Stop'
try { [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12 } catch {}

# TODO: confirm the final GitHub repository before publishing.
$Repo       = 'brunonakai/fsq-sender'
$HookFile   = 'FlightSquadHook.lua'
$ConfigFile = 'FlightSquad.lua'
$DefaultUrl = 'https://flightsquad.net/api/public/dcs/ingest'

# ---- Language ---------------------------------------------------------------------------------------------------
# English is built in. pt, es and ru come from tools\lang\<code>.json (UTF-8), read from disk or downloaded from GitHub,
# which keeps this script plain ASCII (safe to pipe to iex).
$Supported = @('pt', 'en', 'es', 'ru')
$SetupDir  = Join-Path $(if ($env:LOCALAPPDATA) { $env:LOCALAPPDATA } else { [IO.Path]::GetTempPath() }) 'FlightSquad'
$SetupFile = Join-Path $SetupDir 'setup.json'
try { [Console]::OutputEncoding = [Text.Encoding]::UTF8 } catch {}

$S = @{
  en = @{
    b_cfg = 'CONFIGURED'
    b_latest = 'UP TO DATE'
    b_nocfg = 'MISSING'
    b_none = 'NOT INSTALLED'
    b_update = 'UPDATE {0}'
    backup = 'Backup saved in {0}'
    bad_dl = 'The downloaded file does not look like the Flight Squad hook. Nothing was installed.'
    bad_folder = 'That folder does not exist.'
    cfg_ok = 'Configuration written to {0}'
    changes = 'What changed'
    choose = 'Choose'
    del_cfg_q = 'Also delete the config (with your token) and the hook logs?'
    folder = 'Folder'
    folder_prompt = 'Folder'
    folders = 'DCS folders (Saved Games)'
    hint_menu = 'Arrow keys + Enter, or type the number. Esc goes back.'
    hook_ok = 'Hook {0} copied to {1}'
    interval = 'Send interval in seconds, minimum 10'
    interval_bad = 'Enter a whole number, 10 or more.'
    invalid = 'Invalid option.'
    last_used = 'last used'
    lang_auto = 'Auto (Windows language)'
    lbl_config = 'Config'
    lbl_folder = 'Folder'
    lbl_hook = 'Hook'
    lbl_interval = 'Send Interval'
    lbl_msglang = 'In-game Messages'
    lbl_skip = 'Skip Server Player'
    lock_off = 'Note: slot_lock = false is set in your file (slot lock disabled). Edit the file by hand to change it.'
    menu0 = 'Exit'
    menu1 = 'Install / update the hook'
    menu2 = 'Configure (token, interval, options)'
    menu3 = 'Show status'
    menu4 = 'Check for updates'
    menu5 = 'Uninstall'
    menu6 = 'Language'
    msglang_auto = 'Auto (each pilot''s language)'
    msglang_help = 'Language of the chat messages pilots see in the game (-fsq ...). Auto uses each pilot''s language on the site; pilots not linked yet get English.'
    no = 'no'
    no_folders = 'No DCS folder found. Type the full path of your Saved Games\DCS folder.'
    no_hook = 'No hook available to install (offline and no bundled copy).'
    no_words = 'n,no'
    none = 'not installed'
    ny = '[y/N]'
    offline = 'Could not check for updates (offline?). Using the hook bundled with this tool, if any.'
    other = 'Type another folder'
    others = 'Other hooks found in Scripts\Hooks'
    others_tip = 'They can run together. If another tool also blocks slots (for example DCSServerBot), either one can stop a pilot. To leave slots to the other tool, set slot_lock = false in Config\FlightSquad.lua by hand.'
    pause = 'Press Enter to continue'
    removed = 'Hook removed. Restart the DCS server to unload it.'
    restart = 'Restart the DCS server (or the mission) for changes to take effect.'
    sec = 's'
    sha = 'SHA-256 of the downloaded hook'
    skip = 'Dedicated server? Do not count the server''s own "player" (Skip Server Player)'
    step_interval = 'Send interval'
    step_msglang = 'In-game messages'
    step_server = 'Server type'
    step_token = 'Server token'
    summary = 'Summary'
    title = 'FSQ Sender setup'
    token = 'Token'
    token_bad = 'Invalid token. It looks like fsq_ followed by letters and numbers.'
    token_cur = 'Server token (current: {0}, Enter keeps it)'
    token_new = 'Server token (fsq_...)'
    uninstall_q = 'Remove the hook from this DCS folder?'
    up_to_date = 'You already have the latest version ({0}).'
    update_q = 'Version {0} is available (installed: {1}). Update now? Your config is kept.'
    write = 'Write the configuration?'
    yes = 'yes'
    yes_words = 'y,yes'
    yn = '[Y/n]'
  }
}

$script:Strings = @{}
function T([string]$Key, [object[]]$A) {
  $v = $script:Strings[$Key]
  if ([string]::IsNullOrEmpty($v)) { $v = $S.en[$Key] }
  if ([string]::IsNullOrEmpty($v)) { return $Key }
  if ($null -eq $A -or $A.Count -eq 0) { return $v }
  return ($v -f $A)
}
function Get-LangPref {
  if ($Lang) { return $Lang.ToLower() }
  try {
    if (Test-Path -LiteralPath $SetupFile) {
      $j = [IO.File]::ReadAllText($SetupFile, [Text.Encoding]::UTF8) | ConvertFrom-Json
      if ($j.lang) { return [string]$j.lang }
    }
  } catch {}
  return 'auto'
}
function Save-LangPref([string]$Pref) {
  try {
    [void](New-Item -ItemType Directory -Path $SetupDir -Force)
    [IO.File]::WriteAllText($SetupFile, ('{"lang":"' + $Pref + '"}'), (New-Object System.Text.UTF8Encoding($false)))
  } catch {}
}
function Resolve-Lang([string]$Pref) {
  if ($Supported -contains $Pref) { return $Pref }
  $c = 'en'
  try { $c = (Get-UICulture).TwoLetterISOLanguageName } catch {}
  if ($Supported -contains $c) { return $c }
  return 'en'
}
function Read-LangFile([string]$Code) {
  try {
    $json = $null
    if ($PSScriptRoot) {
      $f = Join-Path $PSScriptRoot "lang\$Code.json"
      if (Test-Path -LiteralPath $f) { $json = [IO.File]::ReadAllText($f, [Text.Encoding]::UTF8) }
    }
    if (-not $json) {
      $r = Invoke-WebRequest -Uri "https://raw.githubusercontent.com/$Repo/main/tools/lang/$Code.json" -UseBasicParsing -TimeoutSec 8
      $json = [Text.Encoding]::UTF8.GetString($r.RawContentStream.ToArray())
    }
    $o = $json.TrimStart([char]0xFEFF) | ConvertFrom-Json
    $h = @{}
    foreach ($prop in $o.PSObject.Properties) { $h[$prop.Name] = [string]$prop.Value }
    return $h
  } catch { return $null }
}
function Set-Language([string]$Pref) {
  $code = Resolve-Lang $Pref
  $script:LangPref = $Pref
  $script:UiLang = $code
  $script:Strings = @{}
  if ($code -ne 'en') {
    $h = Read-LangFile $code
    if ($h) { $script:Strings = $h }
  }
}
function Get-LangName([string]$Code) {
  switch ($Code) {
    'pt' { return ('Portugu' + [char]0xEA + 's') }
    'en' { return 'English' }
    'es' { return ('Espa' + [char]0xF1 + 'ol') }
    'ru' { return (-join ([char[]](0x420, 0x443, 0x441, 0x441, 0x43A, 0x438, 0x439))) }
  }
  return $Code
}
Set-Language (Get-LangPref)

# ---- Console helpers --------------------------------------------------------------------------------------------
function Say([string]$Text, [string]$Color = 'Gray') { Write-Host $Text -ForegroundColor $Color }
function Rule { Say ('-' * 60) 'DarkGray' }
function Ask([string]$Prompt, [string]$Default = '') {
  $suffix = ''
  if ($Default -ne '') { $suffix = " [$Default]" }
  $a = Read-Host ("  $Prompt$suffix")
  if ([string]::IsNullOrWhiteSpace($a)) { return $Default }
  return $a.Trim()
}
function AskYesNo([string]$Prompt, [bool]$Default = $true) {
  $hint = if ($Default) { T 'yn' } else { T 'ny' }
  $yes = @('y', 'yes') + @((T 'yes_words') -split ',')
  $no = @('n', 'no') + @((T 'no_words') -split ',')
  while ($true) {
    $a = (Read-Host "  $Prompt $hint").Trim().ToLower()
    if ($a -eq '') { return $Default }
    if ($yes -contains $a) { return $true }
    if ($no -contains $a) { return $false }
  }
}
function Pause-Menu { [void](Read-Host ("  " + (T 'pause'))) }
function YesNoText([bool]$B) { if ($B) { T 'yes' } else { T 'no' } }
function MaskToken([string]$Tok) {
  if ($Tok.Length -le 8) { return 'fsq_****' }
  return ($Tok.Substring(0, 4) + ([string][char]0x2022 * 4) + $Tok.Substring($Tok.Length - 4))
}

# ---- Look and feel ----------------------------------------------------------------------------------------------
$script:Box = @{ H = [string][char]0x2500; V = [string][char]0x2502; TL = [string][char]0x250C; TR = [string][char]0x2510; BL = [string][char]0x2514; BR = [string][char]0x2518 }
$script:Width = 62
function Badge([string]$Text, [string]$Color) { Write-Host (' ' + $Text + ' ') -ForegroundColor Black -BackgroundColor $Color -NoNewline }
function Show-Banner {
  $b = $script:Box; $w = $script:Width
  Say ''
  Say ($b.TL + ($b.H * ($w - 2)) + $b.TR) 'DarkYellow'
  $l1 = '  FLIGHT SQUAD'.PadRight($w - 2)
  $l2 = ('  ' + (T 'title')).PadRight($w - 2)
  Write-Host $b.V -ForegroundColor DarkYellow -NoNewline; Write-Host $l1 -ForegroundColor Yellow -NoNewline; Write-Host $b.V -ForegroundColor DarkYellow
  Write-Host $b.V -ForegroundColor DarkYellow -NoNewline; Write-Host $l2 -ForegroundColor White -NoNewline; Write-Host $b.V -ForegroundColor DarkYellow
  Say ($b.BL + ($b.H * ($w - 2)) + $b.BR) 'DarkYellow'
}
function Show-Section([string]$Text) { Say ''; Say ('  ' + $Text.ToUpper()) 'Yellow'; Say ('  ' + ($script:Box.H * $Text.Length)) 'DarkYellow' }
function Show-Step([int]$N, [int]$Total, [string]$Text) {
  Say ''
  Write-Host ('  {0}/{1}  ' -f $N, $Total) -ForegroundColor DarkYellow -NoNewline
  Write-Host $Text -ForegroundColor Cyan
}
function Show-Row([string]$Label, [string]$Value, [string]$Color = 'Gray') {
  Write-Host ('  {0,-30}' -f $Label) -ForegroundColor DarkGray -NoNewline
  Write-Host $Value -ForegroundColor $Color
}
function Show-Ok([string]$Text) { Write-Host '  ' -NoNewline; Badge 'OK' 'Green'; Write-Host (' ' + $Text) -ForegroundColor Green }
function Show-Warn([string]$Text) { Write-Host '  ' -NoNewline; Badge '!' 'Yellow'; Write-Host (' ' + $Text) -ForegroundColor Yellow }
function Show-Err([string]$Text) { Write-Host '  ' -NoNewline; Badge 'X' 'Red'; Write-Host (' ' + $Text) -ForegroundColor Red }
function Get-ItemKey([string]$Item) { return ($Item.Trim() -split '\s+')[0] }
# Arrow-key menu. Items look like "1  Text"; typing the number also works. Returns the index, or -1 for Esc.
function Select-Menu([string[]]$Items, [int]$Default = 0) {
  $interactive = $true
  try { if ([Console]::IsInputRedirected -or $Host.Name -like '*ISE*') { $interactive = $false } } catch { $interactive = $false }
  if (-not $interactive) {
    foreach ($it in $Items) { Say ('  ' + $it) }
    while ($true) {
      $c = (Read-Host ('  ' + (T 'choose'))).Trim()
      for ($i = 0; $i -lt $Items.Count; $i++) { if ((Get-ItemKey $Items[$i]) -eq $c) { return $i } }
      Say ('  ' + (T 'invalid')) 'Yellow'
    }
  }
  $w = ($Items | ForEach-Object { $_.Length } | Measure-Object -Maximum).Maximum + 6
  $idx = [Math]::Min([Math]::Max($Default, 0), $Items.Count - 1)
  foreach ($it in $Items) { Say '' }
  $top = [Console]::CursorTop - $Items.Count
  if ($top -lt 0) { $top = 0 }
  while ($true) {
    [Console]::SetCursorPosition(0, $top)
    for ($i = 0; $i -lt $Items.Count; $i++) {
      if ($i -eq $idx) { $line = ('  > ' + $Items[$i]).PadRight($w); Write-Host $line -ForegroundColor Black -BackgroundColor DarkYellow }
      else { $line = ('    ' + $Items[$i]).PadRight($w); Write-Host $line -ForegroundColor Gray }
    }
    $k = [Console]::ReadKey($true)
    switch ($k.Key) {
      'UpArrow' { $idx = ($idx - 1 + $Items.Count) % $Items.Count }
      'DownArrow' { $idx = ($idx + 1) % $Items.Count }
      'Home' { $idx = 0 }
      'End' { $idx = $Items.Count - 1 }
      'Enter' { return $idx }
      'Escape' { return -1 }
      default {
        $ch = [string]$k.KeyChar
        for ($i = 0; $i -lt $Items.Count; $i++) { if ((Get-ItemKey $Items[$i]) -eq $ch) { return $i } }
      }
    }
  }
}

# ---- DCS folders ------------------------------------------------------------------------------------------------
function Get-SavedGamesRoots {
  $roots = New-Object System.Collections.Generic.List[string]
  try {
    $key = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\User Shell Folders'
    $v = (Get-ItemProperty -Path $key -ErrorAction Stop).'{4C5C32FF-BB9D-43B0-B5B4-2D72E54EAAA4}'
    if ($v) { $roots.Add([Environment]::ExpandEnvironmentVariables($v)) }
  } catch {}
  if ($env:USERPROFILE) { $roots.Add((Join-Path $env:USERPROFILE 'Saved Games')) }
  return @($roots | Where-Object { $_ -and (Test-Path -LiteralPath $_) } | Select-Object -Unique)
}
function Find-DcsFolders {
  $found = @()
  foreach ($root in (Get-SavedGamesRoots)) {
    $found += @(Get-ChildItem -LiteralPath $root -Directory -Filter 'DCS*' -ErrorAction SilentlyContinue |
      Where-Object { (Test-Path -LiteralPath (Join-Path $_.FullName 'Config')) -or (Test-Path -LiteralPath (Join-Path $_.FullName 'Scripts')) } |
      ForEach-Object { $_.FullName })
  }
  return @($found | Select-Object -Unique)
}
function Select-DcsFolder {
  if ($script:Dcs) { return $script:Dcs }
  $list = @(Find-DcsFolders)
  Show-Section (T 'folders')
  if ($list.Count -eq 0) { Show-Warn (T 'no_folders') }
  Say ''
  $items = @()
  for ($i = 0; $i -lt $list.Count; $i++) {
    $note = ''
    $lg = Join-Path $list[$i] 'Logs\dcs.log'
    if (Test-Path -LiteralPath $lg) { $note = '   (' + (T 'last_used') + ' ' + (Get-Item -LiteralPath $lg).LastWriteTime.ToString('yyyy-MM-dd HH:mm') + ')' }
    $items += ('{0}  {1}{2}' -f ($i + 1), $list[$i], $note)
  }
  $items += ('{0}  {1}' -f ($list.Count + 1), (T 'other'))
  while ($true) {
    $n = Select-Menu $items 0
    if ($n -lt 0) { throw (T 'invalid') }
    if ($n -lt $list.Count) { $script:Dcs = $list[$n]; return $script:Dcs }
    $p = (Ask (T 'folder_prompt') '').Trim('"')
    if ($p -and (Test-Path -LiteralPath $p)) { $script:Dcs = $p; return $script:Dcs }
    Show-Warn (T 'bad_folder')
  }
}
function HookDir([string]$Dcs) { Join-Path $Dcs 'Scripts\Hooks' }
function ConfigPath([string]$Dcs) { Join-Path (Join-Path $Dcs 'Config') $ConfigFile }
function FsqLogDir([string]$Dcs) { Join-Path $Dcs 'Logs\FlightSquad' }

# ---- Hook version and update check --------------------------------------------------------------------------------
function Get-HookVersion([string]$Path) {
  if (-not (Test-Path -LiteralPath $Path)) { return $null }
  $m = Select-String -LiteralPath $Path -Pattern 'version\s*=\s*"fsq-hook\s+([0-9][0-9.]*)"' -List -ErrorAction SilentlyContinue
  if ($m) { return $m.Matches[0].Groups[1].Value }
  return $null
}
function Compare-Versions([string]$A, [string]$B) {
  try { return ([version]$A).CompareTo([version]$B) } catch { return 0 }
}
function Get-LatestRelease {
  try {
    $r = Invoke-RestMethod -Uri "https://api.github.com/repos/$Repo/releases/latest" -Headers @{ 'User-Agent' = 'fsq-setup' } -TimeoutSec 8
    $tag = [string]$r.tag_name
    return @{ Tag = $tag; Version = $tag.TrimStart('v', 'V'); Notes = [string]$r.body }
  } catch { return $null }
}
function Get-BundledHook {
  if (-not $PSScriptRoot) { return $null }
  $p = Join-Path $PSScriptRoot '..\hook\FlightSquadHook.lua'
  if (Test-Path -LiteralPath $p) { return (Resolve-Path -LiteralPath $p).Path }
  return $null
}
function Test-HookFile([string]$Path) {
  if (-not (Test-Path -LiteralPath $Path)) { return $false }
  $head = Get-Content -LiteralPath $Path -TotalCount 1 -ErrorAction SilentlyContinue
  return (($head -like '-- Flight Squad*') -and ($null -ne (Get-HookVersion $Path)))
}
# Returns @{ Path; Version } of the hook to install, or $null. Never installs anything by itself.
function Resolve-HookSource($Latest, [string]$InstalledVersion) {
  if ($Latest) {
    $url = "https://raw.githubusercontent.com/$Repo/$($Latest.Tag)/hook/$HookFile"
    $tmp = Join-Path ([IO.Path]::GetTempPath()) ("fsq-hook-" + [guid]::NewGuid().ToString('N') + '.lua')
    try {
      Invoke-WebRequest -Uri $url -OutFile $tmp -UseBasicParsing -TimeoutSec 30
      if (-not (Test-HookFile $tmp)) { Say ("  " + (T 'bad_dl')) 'Red'; Remove-Item -LiteralPath $tmp -ErrorAction SilentlyContinue; return $null }
      Say ("  " + (T 'sha') + ': ' + (Get-FileHash -LiteralPath $tmp -Algorithm SHA256).Hash.ToLower()) 'DarkGray'
      return @{ Path = $tmp; Version = (Get-HookVersion $tmp); Temp = $true }
    } catch { Say ("  " + (T 'offline')) 'Yellow' }
  } else { Say ("  " + (T 'offline')) 'Yellow' }
  $b = Get-BundledHook
  if ($b -and (Test-HookFile $b)) { return @{ Path = $b; Version = (Get-HookVersion $b); Temp = $false } }
  return $null
}

# ---- Config read/write --------------------------------------------------------------------------------------------
function Read-FsqConfig([string]$Dcs) {
  $cfg = @{ token = ''; url = $DefaultUrl; interval = 15; skip = $true; lock = $true; exempt = @(); language = 'auto' }
  $path = ConfigPath $Dcs
  if (-not (Test-Path -LiteralPath $path)) { return $cfg }
  $lines = Get-Content -LiteralPath $path -Encoding UTF8 | ForEach-Object { $_ -replace '--.*$', '' }
  $txt = $lines -join "`n"
  if ($txt -match 'token\s*=\s*"(fsq_[0-9a-fA-F]+)"') { $cfg.token = $Matches[1] }
  if ($txt -match 'url\s*=\s*"(https://[^"]+)"') { $cfg.url = $Matches[1] }
  if ($txt -match 'interval\s*=\s*(\d+)') { $cfg.interval = [int]$Matches[1] }
  if ($txt -match 'skip_server_player\s*=\s*(true|false)') { $cfg.skip = ($Matches[1] -eq 'true') }
  if ($txt -match 'slot_lock\s*=\s*(true|false)') { $cfg.lock = ($Matches[1] -eq 'true') }
  if ($txt -match 'language\s*=\s*"(auto|pt|en|es|ru)"') { $cfg.language = $Matches[1] }
  if ($txt -match 'slot_lock_exempt\s*=\s*\{([^}]*)\}') {
    $cfg.exempt = @([regex]::Matches($Matches[1], '"([0-9a-fA-F]{32})"') | ForEach-Object { $_.Groups[1].Value })
  }
  return $cfg
}
function LuaBool([bool]$B) { if ($B) { 'true' } else { 'false' } }
function Write-FsqConfig([string]$Dcs, $Cfg) {
  $path = ConfigPath $Dcs
  $dir = Split-Path -Parent $path
  if (-not (Test-Path -LiteralPath $dir)) { [void](New-Item -ItemType Directory -Path $dir -Force) }
  if (Test-Path -LiteralPath $path) {
    $bk = Join-Path (FsqLogDir $Dcs) 'backup'
    [void](New-Item -ItemType Directory -Path $bk -Force)
    $dest = Join-Path $bk ("FlightSquad.lua." + (Get-Date -Format 'yyyyMMdd-HHmmss') + '.bak')
    Copy-Item -LiteralPath $path -Destination $dest
    Say ("  " + (T 'backup' @($dest))) 'DarkGray'
  }
  $ex = ($Cfg.exempt | ForEach-Object { '"' + $_ + '"' }) -join ', '
  $text = (@(
    '-- Written by fsq-setup.ps1. Safe to edit by hand.',
    'return {',
    ('  token = "{0}",' -f $Cfg.token),
    ('  url = "{0}",' -f $Cfg.url),
    ('  interval = {0},              -- seconds between sends (minimum 10)' -f $Cfg.interval),
    ('  skip_server_player = {0},  -- dedicated server: do not count the server''s own "player"' -f (LuaBool $Cfg.skip)),
    ('  language = "{0}",          -- in-game chat messages: auto (each pilot''s language on the site), pt, en, es or ru' -f $Cfg.language),
    $(if (-not $Cfg.lock) { '  slot_lock = false,          -- advanced: turns the ATO slot lock off (default is on)' } else { $null }),
    ('  slot_lock_exempt = {{ {0} }},      -- UCIDs that may always take any slot' -f $ex),
    '}'
  ) | Where-Object { $null -ne $_ }) -join "`r`n"
  # UTF-8 without BOM: the DCS Lua loader does not accept a BOM.
  [IO.File]::WriteAllText($path, $text + "`r`n", (New-Object System.Text.UTF8Encoding($false)))
  Show-Ok (T 'cfg_ok' @($path))
}

# ---- Actions ----------------------------------------------------------------------------------------------------
function Show-OtherHooks([string]$Dcs) {
  $dir = HookDir $Dcs
  if (-not (Test-Path -LiteralPath $dir)) { return }
  $others = @(Get-ChildItem -LiteralPath $dir -Filter '*.lua' -File -ErrorAction SilentlyContinue | Where-Object { $_.Name -ne $HookFile })
  if ($others.Count -eq 0) { return }
  Say ''
  Say ("  " + (T 'others') + ':') 'Cyan'
  foreach ($f in $others) {
    Say ("    - " + $f.Name) 'Gray'
  }
  Say ("  " + (T 'others_tip')) 'Yellow'
}
function Install-Hook([string]$Dcs, $Latest) {
  $target = Join-Path (HookDir $Dcs) $HookFile
  $installed = Get-HookVersion $target
  $src = Resolve-HookSource $Latest $installed
  if (-not $src) { Say ("  " + (T 'no_hook')) 'Red'; return $false }
  if ($installed -and (Compare-Versions $src.Version $installed) -le 0) {
    Show-Ok (T 'up_to_date' @($installed))
    if ($src.Temp) { Remove-Item -LiteralPath $src.Path -ErrorAction SilentlyContinue }
    return $true
  }
  if ($installed) {
    if ($Latest -and $Latest.Notes) {
      Say ("  " + (T 'changes') + ':') 'Cyan'
      ($Latest.Notes -split "`n" | Select-Object -First 8) | ForEach-Object { Say ("    " + $_.TrimEnd()) 'Gray' }
    }
    if (-not (AskYesNo (T 'update_q' @($src.Version, $installed)) $true)) {
      if ($src.Temp) { Remove-Item -LiteralPath $src.Path -ErrorAction SilentlyContinue }
      return $false
    }
  }
  $hooks = HookDir $Dcs
  [void](New-Item -ItemType Directory -Path $hooks -Force)
  if (Test-Path -LiteralPath $target) {
    # Backups never go inside Scripts\Hooks: DCS would try to load them.
    $bk = Join-Path (FsqLogDir $Dcs) 'backup'
    [void](New-Item -ItemType Directory -Path $bk -Force)
    $dest = Join-Path $bk ("FlightSquadHook.lua." + (Get-Date -Format 'yyyyMMdd-HHmmss') + '.bak')
    Copy-Item -LiteralPath $target -Destination $dest
    Say ("  " + (T 'backup' @($dest))) 'DarkGray'
  }
  Copy-Item -LiteralPath $src.Path -Destination $target -Force
  if ($src.Temp) { Remove-Item -LiteralPath $src.Path -ErrorAction SilentlyContinue }
  Show-Ok (T 'hook_ok' @($src.Version, $hooks))
  Show-OtherHooks $Dcs
  Show-Warn (T 'restart')
  return $true
}
function Invoke-Configure([string]$Dcs) {
  $cfg = Read-FsqConfig $Dcs
  Show-Section (T 'menu2')
  Show-Step 1 4 (T 'step_token')
  while ($true) {
    $prompt = if ($cfg.token) { T 'token_cur' @((MaskToken $cfg.token)) } else { T 'token_new' }
    $t = Ask $prompt ''
    if ($t -eq '' -and $cfg.token) { break }
    if ($t -match '^fsq_[0-9a-fA-F]+$') { $cfg.token = $t; break }
    Show-Warn (T 'token_bad')
  }
  Show-Step 2 4 (T 'step_interval')
  while ($true) {
    $v = Ask (T 'interval') ([string]$cfg.interval)
    $n = 0
    if ([int]::TryParse($v, [ref]$n) -and $n -ge 10) { $cfg.interval = $n; break }
    Show-Warn (T 'interval_bad')
  }
  Show-Step 3 4 (T 'step_server')
  $cfg.skip = AskYesNo (T 'skip') $cfg.skip
  Show-Step 4 4 (T 'step_msglang')
  Say ('  ' + (T 'msglang_help')) 'DarkGray'
  Say ''
  $codes = @('auto', 'pt', 'en', 'es', 'ru')
  $mitems = @(('1  ' + (T 'msglang_auto')))
  for ($i = 1; $i -lt $codes.Count; $i++) { $mitems += ('{0}  {1}' -f ($i + 1), (Get-LangName $codes[$i])) }
  $cur = [Array]::IndexOf($codes, $cfg.language); if ($cur -lt 0) { $cur = 0 }
  $pick = Select-Menu $mitems $cur
  if ($pick -ge 0) { $cfg.language = $codes[$pick] }
  Show-Section (T 'summary')
  Show-Row (T 'folder') $Dcs
  Show-Row (T 'token') (MaskToken $cfg.token) 'White'
  Show-Row (T 'lbl_interval') ('{0} {1}' -f $cfg.interval, (T 'sec')) 'White'
  Show-Row (T 'lbl_skip') (YesNoText $cfg.skip) 'White'
  Show-Row (T 'lbl_msglang') $(if ($cfg.language -eq 'auto') { T 'msglang_auto' } else { Get-LangName $cfg.language }) 'White'
  if (-not $cfg.lock) { Show-Warn (T 'lock_off') }
  Say ''
  if (AskYesNo (T 'write') $true) {
    Write-FsqConfig $Dcs $cfg
    Show-Warn (T 'restart')
  }
}
function Show-Panel([string]$Dcs, $Latest, [switch]$Detailed) {
  Say ''
  if (-not $Dcs) { Show-Row (T 'lbl_folder') '-' 'DarkGray'; return }
  Show-Row (T 'lbl_folder') $Dcs 'White'
  $target = Join-Path (HookDir $Dcs) $HookFile
  $v = Get-HookVersion $target
  $hookPad = if ($v) { 30 } else { 29 }
  Write-Host ('  ' + (T 'lbl_hook').PadRight($hookPad)) -ForegroundColor DarkGray -NoNewline
  if (-not $v) { Badge (T 'b_none') 'Red' }
  else {
    Write-Host ($v + ' ') -ForegroundColor White -NoNewline
    if ($Latest -and (Compare-Versions $Latest.Version $v) -gt 0) { Badge (T 'b_update' @($Latest.Version)) 'Yellow' }
    elseif ($Latest) { Badge (T 'b_latest') 'Green' }
  }
  Write-Host ''
  Write-Host ('  {0,-29}' -f (T 'lbl_config')) -ForegroundColor DarkGray -NoNewline
  if (Test-Path -LiteralPath (ConfigPath $Dcs)) {
    $c = Read-FsqConfig $Dcs
    Badge (T 'b_cfg') 'Green'
    Write-Host (' token ' + $(if ($c.token) { MaskToken $c.token } else { '-' })) -ForegroundColor Gray
    if ($Detailed) {
      Show-Row (T 'lbl_interval') ('{0} {1}' -f $c.interval, (T 'sec')) 'Gray'
      Show-Row (T 'lbl_skip') (YesNoText $c.skip) 'Gray'
      Show-Row (T 'lbl_msglang') $(if ($c.language -eq 'auto') { T 'msglang_auto' } else { Get-LangName $c.language }) 'Gray'
    }
  } else { Badge (T 'b_nocfg') 'Red'; Write-Host '' }
}
function Invoke-LanguageMenu {
  Show-Section (T 'menu6')
  Say ''
  $codes = @('auto', 'pt', 'en', 'es', 'ru')
  $items = @(('1  ' + (T 'lang_auto') + ' (' + (Get-LangName (Resolve-Lang 'auto')) + ')'))
  for ($i = 1; $i -lt $codes.Count; $i++) { $items += ('{0}  {1}' -f ($i + 1), (Get-LangName $codes[$i])) }
  $cur = [Array]::IndexOf($codes, $script:LangPref); if ($cur -lt 0) { $cur = 0 }
  $n = Select-Menu $items $cur
  if ($n -ge 0) { Save-LangPref $codes[$n]; Set-Language $codes[$n] }
}
function Show-Status([string]$Dcs, $Latest) {
  Show-Section (T 'menu3')
  Show-Panel $Dcs $Latest -Detailed
  Show-OtherHooks $Dcs
}
function Invoke-Uninstall([string]$Dcs) {
  $target = Join-Path (HookDir $Dcs) $HookFile
  if (-not (Test-Path -LiteralPath $target)) { Say ("  " + (T 'none')) 'Yellow'; return }
  if (-not (AskYesNo (T 'uninstall_q') $false)) { return }
  Remove-Item -LiteralPath $target -Force
  if (AskYesNo (T 'del_cfg_q') $false) {
    Remove-Item -LiteralPath (ConfigPath $Dcs) -Force -ErrorAction SilentlyContinue
    Remove-Item -LiteralPath (FsqLogDir $Dcs) -Recurse -Force -ErrorAction SilentlyContinue
  }
  Show-Ok (T 'removed')
}

# ---- Main menu --------------------------------------------------------------------------------------------------
$script:Dcs = $null
# With a single DCS folder there is nothing to choose: select it right away so the panel shows the installed version.
$autoFolders = @(Find-DcsFolders)
if ($autoFolders.Count -eq 1) { $script:Dcs = $autoFolders[0] }
$latest = Get-LatestRelease
$last = 0
while ($true) {
  try { Clear-Host } catch {}
  Show-Banner
  Show-Panel $script:Dcs $latest
  Say ''
  Say ('  ' + (T 'hint_menu')) 'DarkGray'
  Say ''
  $items = @(('1  ' + (T 'menu1')), ('2  ' + (T 'menu2')), ('3  ' + (T 'menu3')), ('4  ' + (T 'menu4')), ('5  ' + (T 'menu5')), ('6  ' + (T 'menu6') + ': ' + $(if ($script:LangPref -eq 'auto') { T 'lang_auto' } else { Get-LangName $script:LangPref })), ('0  ' + (T 'menu0')))
  $sel = Select-Menu $items $last
  if ($sel -lt 0 -or $sel -eq 6) { Say ''; return }
  $last = $sel
  Say ''
  if ($sel -eq 5) { Invoke-LanguageMenu; continue }
  try {
    $d = Select-DcsFolder
    switch ($sel) {
      0 { [void](Install-Hook $d $latest)
          if (-not (Test-Path -LiteralPath (ConfigPath $d))) { Invoke-Configure $d } }
      1 { Invoke-Configure $d }
      2 { Show-Status $d $latest }
      3 { $latest = Get-LatestRelease
          if (-not $latest) { Show-Warn (T 'offline') }
          else {
            $iv = Get-HookVersion (Join-Path (HookDir $d) $HookFile)
            if ($iv -and (Compare-Versions $latest.Version $iv) -le 0) { Show-Ok (T 'up_to_date' @($iv)) }
            else { [void](Install-Hook $d $latest) }
          } }
      4 { Invoke-Uninstall $d }
    }
  } catch {
    Show-Err $_.Exception.Message
  }
  Say ''
  Pause-Menu
}
