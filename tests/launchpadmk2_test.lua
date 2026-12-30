-- Offline behaviour tests for LaunchpadMk2 with a fake MPC scripting host.
-- Run from the repository root: lua5.4 tests/launchpadmk2_test.lua

local function fail(msg)
  io.stderr:write("FAIL: " .. tostring(msg) .. "\n")
  os.exit(1)
end

local function check(cond, msg)
  if not cond then fail(msg or "check failed") end
end

local function eq(a, b, msg)
  if a ~= b then fail((msg or "value") .. ": expected " .. tostring(b) .. ", got " .. tostring(a)) end
end

local calls = {}
local dev, tui
local mappedNotes, mappedCC = {}, {}
local sysex = {}
local uiFeedback, timerStarted, timerStopped = {}, nil, false
local mpcCalls = {}

local function rec(name, a, b) calls[#calls + 1] = { name = name, a = a, b = b } end
local function mrec(name, a, b) mpcCalls[#mpcCalls + 1] = { name = name, a = a, b = b } end

local function reset()
  calls = {}
  mpcCalls = {}
end

local function reset_sysex() sysex = {} end

local function count(list, name)
  local n = 0
  for _, c in ipairs(list) do if c.name == name then n = n + 1 end end
  return n
end

local function only(list, name)
  for _, c in ipairs(list) do if c.name == name then return c end end
  return nil
end

local function make_ap(tag)
  local ap = { cols = 8, rows = 8, OriginX = 0, OriginY = 0, follows = true,
               clipProperties = {}, sceneProperties = {}, trackProperties = {} }
  for c = 0, 7 do
    ap.clipProperties[c] = {}
    for r = 0, 7 do ap.clipProperties[c][r] = { State = 0 } end
  end
  for r = 0, 7 do
    ap.sceneProperties[r] = { Colour = 0 }
    ap.trackProperties[r] = { State = 4, Colour = 0 }
  end
  -- the MPC scripting API exposes these as plain functions (called with '.', not ':')
  ap.GetColumns = function() return ap.cols end
  ap.GetRows = function() return ap.rows end
  ap.SetColumns = function(n) ap.cols = n; rec(tag .. ".SetColumns", n) end
  ap.SetRows = function(n) ap.rows = n; rec(tag .. ".SetRows", n) end
  ap.SetFollowsTUI = function(v) ap.follows = v; rec(tag .. ".SetFollowsTUI", v) end
  ap.MoveTo = function(x, y) ap.OriginX = x; ap.OriginY = y; rec(tag .. ".MoveTo", x, y) end
  ap.MoveUp = function(n) rec(tag .. ".MoveUp", n) end
  ap.MoveDown = function(n) rec(tag .. ".MoveDown", n) end
  ap.MoveLeft = function(n) rec(tag .. ".MoveLeft", n) end
  ap.MoveRight = function(n) rec(tag .. ".MoveRight", n) end
  ap.BankUp = function(n) rec(tag .. ".BankUp", n) end
  ap.BankDown = function(n) rec(tag .. ".BankDown", n) end
  ap.BankLeft = function(n) rec(tag .. ".BankLeft", n) end
  ap.BankRight = function(n) rec(tag .. ".BankRight", n) end
  ap.TriggerClip = function(c, r) rec(tag .. ".TriggerClip", c, r) end
  ap.StopClipsOnTrack = function(c) rec(tag .. ".StopClipsOnTrack", c) end
  ap.TriggerRow = function(r) rec(tag .. ".TriggerRow", r) end
  ap.SelectClip = function(c, r) rec(tag .. ".SelectClip", c, r) end
  ap.SelectTrack = function(c) rec(tag .. ".SelectTrack", c) end
  return ap
end

dev = make_ap("dev")
tui = make_ap("tui")

launchpadMk2 = {
  midiOut = {
    SendMIDISysex = function(bytes, port) sysex[#sysex + 1] = bytes end,
  },
  timer = {
    Start = function(ms) timerStarted = ms end,
    Stop = function() timerStopped = true end,
    Now = function() return 0 end,
  },
  mappings = {
    script = {
      AddNoteToScript = function(ch, n) mappedNotes[n] = ch end,
      RemoveNoteToScript = function(ch, n) mappedNotes[n] = nil end,
      AddCCToScript = function(ch, cc) mappedCC[cc] = ch end,
      RemoveCCToScript = function(ch, cc) mappedCC[cc] = nil end,
    },
  },
  clipMatrixAperture = dev,
}

mpc = {
  clipMatrixAperture = tui,
  clipMatrix = {
    TriggerClip = function(c, r) mrec("mpc.TriggerClip", c, r) end,
    TriggerRow = function(r) mrec("mpc.TriggerRow", r) end,
    StopTrackClips = function(c) mrec("mpc.StopTrackClips", c) end,
    StopAllClips = function() mrec("mpc.StopAllClips") end,
    SelectClip = function(c, r) mrec("mpc.SelectClip", c, r) end,
    SelectTrack = function(c) mrec("mpc.SelectTrack", c) end,
  },
  sequencer = { TogglePlay = function() mrec("mpc.TogglePlay") end },
  commandManager = { Undo = function() mrec("mpc.Undo") end },
  ui = { ShowTUIFeedback = function(s) uiFeedback[#uiFeedback + 1] = s end },
}

local function set_clip(c, r, state) dev.clipProperties[c][r].State = state end

local function bytes(s)
  local t = {}
  for i = 1, #s do t[i] = s:byte(i) end
  return t
end

local function eq_bytes(s, expected, msg)
  local b = bytes(s)
  if #b ~= #expected then fail((msg or "sysex") .. ": expected " .. #expected .. " bytes, got " .. #b) end
  for i = 1, #expected do
    if b[i] ~= expected[i] then fail((msg or "sysex") .. ": byte " .. i .. " expected " .. expected[i] .. ", got " .. b[i]) end
  end
end

-- decode the RGB frames (command 0x0B) currently in sysex[] into led -> {r,g,b}
local function rgb_map()
  local map = {}
  for _, s in ipairs(sysex) do
    if #s >= 7 and s:byte(6) == 0x0B then
      local j = 7
      while j + 3 <= #s do
        map[s:byte(j)] = { s:byte(j + 1), s:byte(j + 2), s:byte(j + 3) }
        j = j + 4
      end
    end
  end
  return map
end

local function eq_rgb(map, led, r, g, b, msg)
  local c = map[led]
  check(c ~= nil, (msg or "") .. " LED " .. led .. " not sent")
  if c[1] ~= r or c[2] ~= g or c[3] ~= b then
    fail((msg or "") .. " LED " .. led .. ": expected {" .. r .. "," .. g .. "," .. b .. "}, got {"
      .. c[1] .. "," .. c[2] .. "," .. c[3] .. "}")
  end
end

---------------------------------------------------------------------------
-- load
---------------------------------------------------------------------------
dofile("LaunchpadMk2/launchpadMk2.lua")

---------------------------------------------------------------------------
-- OnLoad: mappings, layout sysex, timer, full LED refresh
---------------------------------------------------------------------------
reset(); reset_sysex()
launchpadMk2.OnLoad()

eq(timerStarted, 150, "timer period")
check(#sysex >= 3, "OnLoad sends sysex")
eq_bytes(sysex[1], { 0x00, 0x20, 0x29, 0x02, 0x18, 0x22, 0x00 }, "Session layout sysex")
eq_bytes(sysex[2], { 0x00, 0x20, 0x29, 0x02, 0x18, 0x0E, 0x00 }, "clear all LEDs sysex")

local n_notes, n_cc = 0, 0
for _ in pairs(mappedNotes) do n_notes = n_notes + 1 end
for _ in pairs(mappedCC) do n_cc = n_cc + 1 end
eq(n_notes, 72, "mapped notes (64 grid + 8 right column)")
eq(n_cc, 8, "mapped CCs (104..111)")
check(mappedNotes[11] and mappedNotes[88] and mappedNotes[19] and mappedNotes[89], "grid / right column notes mapped")
check(mappedCC[104] and mappedCC[111], "top row CCs mapped")
check(#uiFeedback == 1 and uiFeedback[1]:find("clip matrix ready"), "UI feedback")

-- full refresh: empty (state 0) grid is off, empty rows are dark
local m0 = rgb_map()
eq_rgb(m0, 11, 0, 0, 0, "empty grid pad")
eq_rgb(m0, 89, 2, 2, 4, "empty row right column")

---------------------------------------------------------------------------
-- grid pads: trigger / stop
---------------------------------------------------------------------------
reset(); reset_sysex()
set_clip(0, 7, 0)                       -- note 11 = col 0, pad row 0 -> MPC row 7
launchpadMk2.HandleMIDINoteOn(0, 11, 127)
local c = only(calls, "dev.TriggerClip")
check(c ~= nil, "note 11 triggers clip")
eq(c.a, 0, "note 11 col"); eq(c.b, 7, "note 11 row")

reset()
set_clip(2, 4, 4)                       -- clip playing: note 43 = col 2, pad row 3 -> row 4
launchpadMk2.HandleMIDINoteOn(0, 43, 127)
check(only(calls, "dev.StopClipsOnTrack") ~= nil and only(calls, "dev.StopClipsOnTrack").a == 2, "playing clip -> StopClipsOnTrack(2)")
check(only(calls, "dev.TriggerClip") == nil, "no TriggerClip when playing")

reset()
launchpadMk2.HandleMIDINoteOn(0, 43, 0)   -- note-on velocity 0 (pad release) is ignored
eq(#calls, 0, "velocity 0 ignored")

reset()
launchpadMk2.HandleMIDINoteOn(1, 11, 127) -- other MIDI channel ignored
eq(#calls, 0, "other channel ignored")

---------------------------------------------------------------------------
-- right column: play/stop sequence rows (no Shift)
---------------------------------------------------------------------------
-- empty row: note 89 -> row 0 launches
reset(); set_clip(1, 0, 0)
launchpadMk2.HandleMIDINoteOn(0, 89, 127)
c = only(calls, "dev.TriggerRow")
check(c ~= nil, "note 89 triggers row 0"); eq(c.a, 0, "note 89 row")

-- row with a playing clip: stop that column's clips instead of TriggerRow
reset(); set_clip(1, 0, 4); set_clip(3, 0, 3)
launchpadMk2.HandleMIDINoteOn(0, 89, 127)
eq(count(calls, "dev.StopClipsOnTrack"), 2, "stops the row's playing columns")
local stopped = {}
for _, cc in ipairs(calls) do if cc.name == "dev.StopClipsOnTrack" then stopped[cc.a] = true end end
check(stopped[1] and stopped[3], "stops columns 1 and 3")
eq(only(calls, "dev.TriggerRow"), nil, "no TriggerRow when the row is playing")

-- note -> row mapping for the whole right column
local right = { { 89, 0 }, { 79, 1 }, { 69, 2 }, { 59, 3 }, { 49, 4 }, { 39, 5 }, { 29, 6 }, { 19, 7 } }
for _, pair in ipairs(right) do
  for r = 0, 7 do for cc = 0, 7 do set_clip(cc, r, 0) end end
  reset()
  launchpadMk2.HandleMIDINoteOn(0, pair[1], 127)
  c = only(calls, "dev.TriggerRow")
  check(c ~= nil, "note " .. pair[1] .. " triggers a row")
  eq(c.a, pair[2], "note " .. pair[1] .. " row")
end
for r = 0, 7 do for cc = 0, 7 do set_clip(cc, r, 0) end end

---------------------------------------------------------------------------
-- cursor arrows (no Shift) move the TUI window by 1; 108..110 trigger rows 4..6
---------------------------------------------------------------------------
for _, pair in ipairs({ { 104, "tui.MoveUp" }, { 105, "tui.MoveDown" }, { 106, "tui.MoveLeft" }, { 107, "tui.MoveRight" } }) do
  reset()
  launchpadMk2.HandleMIDICC(0, pair[1], 127)
  c = only(calls, pair[2])
  check(c ~= nil, "CC " .. pair[1] .. " -> " .. pair[2]); eq(c.a, 1, "step 1")
end
for i, cc in ipairs({ 108, 109, 110 }) do
  reset()
  launchpadMk2.HandleMIDICC(0, cc, 127)
  c = only(calls, "dev.TriggerRow")
  check(c ~= nil, "CC " .. cc .. " triggers row"); eq(c.a, 3 + i, "row for CC " .. cc)
end

---------------------------------------------------------------------------
-- Mixer tap = TriggerRow(7); hold Shift = second command set
---------------------------------------------------------------------------
reset()
launchpadMk2.HandleMIDICC(0, 111, 127)
eq(#calls, 0, "pressing Mixer alone does nothing yet")
launchpadMk2.HandleMIDICC(0, 111, 0)
c = only(calls, "dev.TriggerRow")
check(c ~= nil, "Mixer tap triggers row 7"); eq(c.a, 7, "Mixer tap row")

-- Shift + grid pad -> SelectClip
reset()
launchpadMk2.HandleMIDICC(0, 111, 127)
reset()
launchpadMk2.HandleMIDINoteOn(0, 43, 127)
c = only(calls, "dev.SelectClip")
check(c ~= nil, "Shift+pad SelectClip"); eq(c.a, 2, "SelectClip col"); eq(c.b, 4, "SelectClip row")
check(only(calls, "dev.TriggerClip") == nil, "Shift+pad does not trigger")

-- Shift + right column -> SelectTrack(idx), idx = floor(note/10)-1
reset()
launchpadMk2.HandleMIDINoteOn(0, 89, 127)
c = only(calls, "dev.SelectTrack")
check(c ~= nil, "Shift+right SelectTrack"); eq(c.a, 7, "note 89 -> track 7")
reset()
launchpadMk2.HandleMIDINoteOn(0, 19, 127)
c = only(calls, "dev.SelectTrack")
check(c ~= nil and c.a == 0, "note 19 -> track 0")

-- Shift + cursors -> bank the TUI window by 8
for _, pair in ipairs({ { 104, "tui.BankUp" }, { 105, "tui.BankDown" }, { 106, "tui.BankLeft" }, { 107, "tui.BankRight" } }) do
  reset()
  launchpadMk2.HandleMIDICC(0, pair[1], 127)
  c = only(calls, pair[2])
  check(c ~= nil, "Shift+CC " .. pair[1] .. " -> " .. pair[2]); eq(c.a, 1, "bank amount 1")
end

-- Shift + 108/109/110 -> StopAllClips / TogglePlay / Undo
reset(); launchpadMk2.HandleMIDICC(0, 108, 127)
check(only(mpcCalls, "mpc.StopAllClips") ~= nil, "Shift+108 StopAllClips")
reset(); launchpadMk2.HandleMIDICC(0, 109, 127)
check(only(mpcCalls, "mpc.TogglePlay") ~= nil, "Shift+109 TogglePlay")
reset(); launchpadMk2.HandleMIDICC(0, 110, 127)
check(only(mpcCalls, "mpc.Undo") ~= nil, "Shift+110 Undo")

-- releasing Mixer after a Shift combo must not trigger row 7
reset()
launchpadMk2.HandleMIDICC(0, 111, 0)
eq(only(calls, "dev.TriggerRow"), nil, "Shift release does not trigger row 7")

---------------------------------------------------------------------------
-- LED colours
---------------------------------------------------------------------------
-- reload for a clean full refresh
launchpadMk2.OnUnload()
reset(); reset_sysex(); timerStopped = false
launchpadMk2.OnLoad()
m0 = rgb_map()
eq_rgb(m0, 89, 2, 2, 4, "empty row LED 89")
eq_rgb(m0, 11, 0, 0, 0, "empty grid LED 11")

-- grid: playing clip (state 4) -> bright green {0,63,0}; right column row 0 LED -> BTN_DIM + green boost
reset_sysex(); set_clip(1, 0, 4)
launchpadMk2.HandleTimer()
local m = rgb_map()
eq_rgb(m, 82, 0, 63, 0, "grid state 4 (note 82)")
eq_rgb(m, 89, 15, 28, 28, "row playing LED 89")

-- grid: ready clip (state 2) -> amber {48,32,0}; row 0 has a clip but not playing -> dimmed 62%
reset_sysex(); set_clip(1, 0, 2)
launchpadMk2.HandleTimer()
m = rgb_map()
eq_rgb(m, 82, 48, 32, 0, "grid state 2 (note 82)")
eq_rgb(m, 89, 6, 6, 14, "row ready LED 89")

-- state 3 (will play) counts as playing/armed for the row LED
reset_sysex(); set_clip(1, 0, 3)
launchpadMk2.HandleTimer()
m = rgb_map()
eq_rgb(m, 89, 15, 28, 28, "row armed (state 3) LED 89")

-- Shift held: grid dims to 55%, right column dims, top row shows Shift functions
reset_sysex()
set_clip(1, 0, 4)
launchpadMk2.HandleMIDICC(0, 111, 127)
m = rgb_map()
eq_rgb(m, 82, 0, 35, 0, "grid state 4 dimmed 55% while Shift")
eq_rgb(m, 89, 8, 15, 15, "row LED dimmed 55% while Shift")
eq_rgb(m, 108, 60, 0, 0, "Shift 108 = Stop All red")
eq_rgb(m, 109, 0, 60, 0, "Shift 109 = Play/Stop green")
eq_rgb(m, 110, 55, 38, 0, "Shift 110 = Undo amber")
eq_rgb(m, 111, 63, 63, 63, "Shift 111 = white")

-- no changes -> nothing sent
reset_sysex()
launchpadMk2.HandleTimer()
eq(#sysex, 0, "unchanged LEDs send nothing")

-- release Shift -> normal colours back
set_clip(1, 0, 0); reset_sysex()
launchpadMk2.HandleMIDICC(0, 111, 0)
m = rgb_map()
eq_rgb(m, 82, 0, 0, 0, "grid back to off after Shift release")
eq_rgb(m, 89, 2, 2, 4, "row LED back to dark")

---------------------------------------------------------------------------
-- OnUnload: timer stopped, mappings removed, LEDs cleared
---------------------------------------------------------------------------
reset(); reset_sysex()
launchpadMk2.OnUnload()
check(timerStopped, "timer stopped on unload")
eq(mappedNotes[11], nil, "note mappings removed")
eq(mappedCC[111], nil, "CC mappings removed")
local last = sysex[#sysex]
eq_bytes(last, { 0x00, 0x20, 0x29, 0x02, 0x18, 0x0E, 0x00 }, "clear all LEDs on unload")

print("launchpadmk2_test: all tests passed")
