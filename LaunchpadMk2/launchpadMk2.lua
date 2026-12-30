-- launchpadMk2.lua  -  Novation Launchpad MK2 controller for the MPC Clip Matrix
--
-- Novation Launchpad MK2 -> MPC 3.11 Clip Matrix (8x8), no app needed.
--
-- Launchpad MK2 (Session layout 0, MIDI channel 1 = zero-based 0):
--   8x8 grid pads : notes 11..88   (11 = bottom-left; +1 moves right, +10 moves up)
--   right column  : notes 19..89   (19 = bottom ... 89 = top)
--   top row       : CC 104..111    (left to right; 104..107 are the cursor buttons,
--                                  108 = Session, 109 = User 1, 110 = User 2, 111 = Mixer)
-- The script forces Session layout with the layout sysex on load.
-- LEDs are driven in RGB mode: F0 00 20 29 02 18 0B <led> <r> <g> <b> F7 (r,g,b 0..63).
-- (source: "Launchpad MK2 Programmer's Reference Manual v1.03")
--
-- BASE (no shift):
--   grid pad       -> trigger clip (if it is playing, stop that track's clips instead)
--   right column   -> play/stop sequence ROW (scene launch):
--                     note 89 = row 0, 79 = row 1, 69 = row 2, 59 = row 3,
--                     49 = row 4, 39 = row 5, 29 = row 6, 19 = row 7
--                     if any clip in the row is playing / about to play, the row's playing
--                     clips are stopped (StopClipsOnTrack on those columns); else TriggerRow(row)
--                     LED = row colour: dark if the row has no clips, dimmed when ready,
--                     brighter when the row is playing
--   cursor arrows  -> move the 8x8 window by 1 (CC 104 up, 105 down, 106 left, 107 right)
--   108 Session    -> TriggerRow(4); 109 User 1 -> TriggerRow(5);
--   110 User 2     -> TriggerRow(6); Mixer tap (111) -> TriggerRow(7)
--
-- SHIFT = hold Mixer (CC 111) and press another control:
--   Shift + grid pad        -> SelectClip(col, row) (select the clip/slot in MPC)
--   Shift + right column    -> SelectTrack(idx) (idx 0 bottom ... 7 top = track column)
--   Shift + cursor-up  (104)-> bank window up    (move the 8x8 window by 8 rows)
--   Shift + cursor-dn  (105)-> bank window down
--   Shift + cursor-left(106)-> bank window left  (move by 8 columns)
--   Shift + cursor-rt  (107)-> bank window right
--   Shift + Session    (108)-> StopAllClips()  (stop everything; LED red)
--   Shift + User 1     (109)-> TogglePlay()    (transport play/stop; LED green)
--   Shift + User 2     (110)-> Undo            (mpc.commandManager.Undo; LED amber)
-- While shift is held the grid dims and the top row LEDs show these functions; the arrows
-- are always white when movement is possible (dark at the matrix edge); Mixer LED is white.
--
-- Pad/LED colours follow the MPC clip state:
--   0 no slot (off) . 1 empty (dim) . 2 ready (amber) . 3 will play . 4 playing (green)
--   5 will stop . 6 will record . 7 recording (red) . 8 will stop rec . 9 will overdub
--   10 overdubbing . 11 will stop overdub
-- Row mapping: launchpad TOP pad row = MPC row 0 (top-down, matches the MPC clip
-- matrix display); set FLIP_ROWS=false to make launchpad bottom = row 0.
-- The window can be banked with Shift + cursor keys (aperture origin moves; local pad
-- coordinates are translated with the aperture's own Trigger/Select functions).
--
-- Requires MPC OS 3.11 with "Unverified Controller Scripts" enabled.

local deviceName = "launchpadMk2"
local CH = 0
local SYSEX_HDR = string.char(0x00, 0x20, 0x29, 0x02, 0x18)
local CMD_RGB = 0x0B
local CMD_LAYOUT = 0x22
local CMD_ALL = 0x0E
local TICK_MS = 150
local FLIP_ROWS = true
local SHIFT_CC = 111   -- Mixer button

-- state -> {r,g,b} 0..63
local STATE_COLOURS = {
    {0, 0, 0},      -- 0  No slot
    {4, 6, 16},     -- 1  Empty
    {48, 32, 0},    -- 2  Ready
    {0, 26, 0},     -- 3  Will play
    {0, 63, 0},     -- 4  Playing
    {63, 40, 0},    -- 5  Will stop playing
    {40, 0, 0},     -- 6  Will record
    {63, 0, 0},     -- 7  Recording
    {63, 24, 0},    -- 8  Will stop recording
    {36, 0, 36},    -- 9  Will overdub
    {63, 0, 63},    -- 10 Overdubbing
    {63, 20, 40},   -- 11 Will stop overdubbing
}
local EMPTY_COLOUR = {4, 6, 16}
local DEAD_COLOUR = {2, 2, 4}
local BTN_DIM = {9, 10, 22}

local tick = 0
local ap_ok = false
local ledCache = {}
local lastErr = nil
local shift = false
local shiftUsed = false

local function log_err(where, err)
    local m = tostring(err)
    if m ~= lastErr then
        lastErr = m
        print("launchpadMk2: " .. where .. " error: " .. m)
    end
end

local function clamp63(v)
    v = tonumber(v) or 0
    v = math.floor(v + 0.5)
    if v < 0 then return 0 elseif v > 63 then return 63 end
    return v
end

-- prop(obj, "Name") handles both plain values and property objects (.value)
local function prop(obj, name)
    if obj == nil then return nil end
    local ok, v = pcall(function() return obj[name] end)
    if not ok or v == nil then return nil end
    local ok2, v2 = pcall(function() return v.value end)
    if ok2 and v2 ~= nil then return v2 end
    return v
end

local function aperture()
    local ok, d = pcall(function() return launchpadMk2.clipMatrixAperture end)
    if ok and type(d) == "table" then return d end
    return nil
end

-- state of a clip-matrix row in our aperture (local row 0..7):
-- returns hasClip (any slot with a clip), playing (any clip Will play / Playing)
local function row_state(row)
    local hasClip, playing = false, false
    local d = aperture()
    if d and ap_ok then
        for col = 0, 7 do
            local ok, cp = pcall(function() return d.clipProperties[col][row] end)
            if ok and cp then
                local st = prop(cp, "State")
                if type(st) == "number" then
                    if st >= 2 then hasClip = true end
                    if st == 3 or st == 4 then playing = true end
                end
            end
        end
    end
    return hasClip, playing
end

local function tui_aperture()
    local ok, d = pcall(function() return mpc.clipMatrixAperture end)
    if ok and type(d) == "table" then return d end
    return nil
end

-- make our device aperture show the same window as the MPC screen
local function sync_with_tui()
    local d = aperture()
    local t = tui_aperture()
    if not (d and t) then return end
    local tx, ty = prop(t, "OriginX"), prop(t, "OriginY")
    if type(tx) ~= "number" or type(ty) ~= "number" then return end
    local dx, dy = prop(d, "OriginX"), prop(d, "OriginY")
    if dx ~= tx or dy ~= ty then
        pcall(function() d.SetFollowsTUI(false) end)
        pcall(function() d.MoveTo(tx, ty) end)
        pcall(function() d.SetFollowsTUI(true) end)
    end
end

-- ARGB colour int -> {r,g,b} 0..63
local function argb_to_rgb(c)
    c = math.floor(tonumber(c) or 0)
    if c < 0 then c = 0 end
    local r = math.floor(c / 65536) % 256
    local g = math.floor(c / 256) % 256
    local b = c % 256
    local function s(v)
        local x = math.floor(v * 63 / 255 + 0.5)
        if v > 0 and x < 5 then x = 5 end
        if x > 63 then x = 63 end
        return x
    end
    return {s(r), s(g), s(b)}
end

-- ---------------------------------------------------------------- aperture --
local function setup_aperture(force)
    local d = aperture()
    if not d then ap_ok = false; return false end
    local okc, cw = pcall(function() return d.GetColumns() end)
    local okr, rh = pcall(function() return d.GetRows() end)
    local ox, oy = prop(d, "OriginX"), prop(d, "OriginY")
    local fits = okc and okr and cw == 8 and rh == 8 and type(ox) == "number" and type(oy) == "number"
    if force or not fits then
        -- follow the MPC screen window (its origin is locked to the screen aperture)
        pcall(function() d.SetFollowsTUI(true) end)
        pcall(function() d.SetColumns(8) end)
        pcall(function() d.SetRows(8) end)
        sync_with_tui()
        okc, cw = pcall(function() return d.GetColumns() end)
        okr, rh = pcall(function() return d.GetRows() end)
        ox, oy = prop(d, "OriginX"), prop(d, "OriginY")
    end
    ap_ok = okc and okr and cw == 8 and rh == 8 and type(ox) == "number" and type(oy) == "number"
    return ap_ok
end

-- ---------------------------------------------------------------- LEDs -----
local function set_led(pending, led, r, g, b)
    r, g, b = clamp63(r), clamp63(g), clamp63(b)
    local key = string.format("%d,%d,%d,%d", led, r, g, b)
    if ledCache[led] ~= key then
        ledCache[led] = key
        pending[#pending + 1] = { led, r, g, b }
    end
end

local function flush_leds(pending)
    local n = #pending
    if n == 0 then return end
    local i = 1
    while i <= n do
        -- max 80 entries per message (manual); we never exceed 80
        local last = math.min(n, i + 79)
        local parts = { SYSEX_HDR, string.char(CMD_RGB) }
        for k = i, last do
            local e = pending[k]
            parts[#parts + 1] = string.char(e[1], e[2], e[3], e[4])
        end
        pcall(function() launchpadMk2.midiOut.SendMIDISysex(table.concat(parts), 0) end)
        i = last + 1
    end
end

local function clear_all_leds()
    pcall(function() launchpadMk2.midiOut.SendMIDISysex(SYSEX_HDR .. string.char(CMD_ALL, 0), 0) end)
    ledCache = {}
end

local function dim_colour(c, f)
    return { clamp63(c[1] * f), clamp63(c[2] * f), clamp63(c[3] * f) }
end

local function update_leds()
    local pending = {}
    local d = aperture()
    if d and ap_ok then
        -- grid
        for col = 0, 7 do
            for lp_row = 0, 7 do
                local row = FLIP_ROWS and (7 - lp_row) or lp_row
                local led = 11 + col + 10 * lp_row
                local st = 0
                local ok, cp = pcall(function() return d.clipProperties[col][row] end)
                if ok and cp then
                    local v = prop(cp, "State")
                    if type(v) == "number" then st = v end
                end
                st = math.floor(st)
                if st < 0 then st = 0 elseif st > 11 then st = 11 end
                local c = STATE_COLOURS[st + 1] or EMPTY_COLOUR
                if shift then c = dim_colour(c, 0.55) end
                set_led(pending, led, c[1], c[2], c[3])
            end
        end
        -- right column: play/stop sequence ROW (note 89 = row 0, 79 = row 1, ..., 19 = row 7)
        for idx = 0, 7 do
            local led = 19 + 10 * idx
            local row = 7 - idx
            local hasClip, playing = row_state(row)
            local c = BTN_DIM
            local ok, sp = pcall(function() return d.sceneProperties[row] end)
            if ok and sp then
                local colr = prop(sp, "Colour")
                if type(colr) == "number" and colr ~= 0 then c = argb_to_rgb(colr) end
            end
            if not hasClip then
                c = DEAD_COLOUR
            elseif playing then
                c = { clamp63(c[1] + 6), clamp63(c[2] + 18), clamp63(c[3] + 6) }
            else
                c = dim_colour(c, 0.62)
            end
            if shift then c = dim_colour(c, 0.55) end
            set_led(pending, led, c[1], c[2], c[3])
        end

        -- arrows 104..107: window navigation availability (white = can move, dark = edge)
        local function canmove(name)
            local ok, v = pcall(function() return prop(d, name) end)
            return ok and v == true
        end
        local ar = {
            { 104, "CanMoveUp" }, { 105, "CanMoveDown" },
            { 106, "CanMoveLeft" }, { 107, "CanMoveRight" },
        }
        for i = 1, 4 do
            local a = ar[i]
            local c = canmove(a[2]) and {63, 63, 63} or {8, 8, 12}
            set_led(pending, a[1], c[1], c[2], c[3])
        end
        if shift then
            -- shift-mode: arrows above are bank; 108 StopAll, 109 Play/Stop, 110 Undo, 111 shift
            set_led(pending, 108, 60, 0, 0)      -- StopAllClips (red)
            set_led(pending, 109, 0, 60, 0)      -- TogglePlay (green)
            set_led(pending, 110, 55, 38, 0)     -- Undo (amber)
            set_led(pending, 111, 63, 63, 63)    -- shift held (white)
        else
            -- base: 108..110 + Mixer LED = scene/row trigger for rows 4..7
            for row = 4, 7 do
                local led = 104 + row
                local c = BTN_DIM
                local hasClip, anyPlaying = false, false
                for col = 0, 7 do
                    local ok, cp = pcall(function() return d.clipProperties[col][row] end)
                    if ok and cp then
                        local st = prop(cp, "State")
                        if type(st) == "number" then
                            if st >= 2 then hasClip = true end
                            if st == 4 or st == 3 then anyPlaying = true end
                        end
                    end
                end
                local ok, sp = pcall(function() return d.sceneProperties[row] end)
                if ok and sp then
                    local colr = prop(sp, "Colour")
                    if type(colr) == "number" and colr ~= 0 then c = argb_to_rgb(colr) end
                end
                if not hasClip then
                    c = DEAD_COLOUR
                elseif anyPlaying then
                    c = { clamp63(c[1] + 6), clamp63(c[2] + 18), clamp63(c[3] + 6) }
                end
                set_led(pending, led, c[1], c[2], c[3])
            end
        end
    end
    flush_leds(pending)
end

-- ---------------------------------------------------------------- actions ---
-- All clip actions use the aperture's own local coordinates so the window can be banked.
local function a_trigger_clip(col, row)
    local d = aperture()
    if d and ap_ok then
        pcall(function() d.TriggerClip(col, row) end)
    else
        pcall(function() mpc.clipMatrix.TriggerClip(col, row) end)
    end
end

local function a_stop_track(col)
    local d = aperture()
    if d and ap_ok then
        pcall(function() d.StopClipsOnTrack(col) end)
    else
        pcall(function() mpc.clipMatrix.StopTrackClips(col) end)
    end
end

local function a_trigger_row(row)
    local d = aperture()
    if d and ap_ok then
        pcall(function() d.TriggerRow(row) end)
    else
        pcall(function() mpc.clipMatrix.TriggerRow(row) end)
    end
end

-- play/stop a sequence row (base right column): if any clip in the row is
-- playing / about to play -> stop the row's playing clips (track by track);
-- otherwise launch the row with TriggerRow.
local function toggle_row(row)
    local d = aperture()
    if not (d and ap_ok) then
        pcall(function() mpc.clipMatrix.TriggerRow(row) end)
        return
    end
    local _, playing = row_state(row)
    if playing then
        for col = 0, 7 do
            local ok, cp = pcall(function() return d.clipProperties[col][row] end)
            if ok and cp then
                local st = prop(cp, "State")
                if st == 3 or st == 4 then
                    pcall(function() d.StopClipsOnTrack(col) end)
                end
            end
        end
    else
        pcall(function() d.TriggerRow(row) end)
    end
end

local function a_select_clip(col, row)
    local d = aperture()
    if d and ap_ok then
        pcall(function() d.SelectClip(col, row) end)
    else
        pcall(function() mpc.clipMatrix.SelectClip(col, row) end)
    end
end

local function a_select_track(col)
    local d = aperture()
    if d and ap_ok then
        pcall(function() d.SelectTrack(col) end)
    else
        pcall(function() mpc.clipMatrix.SelectTrack(col) end)
    end
end

local function a_bank(dir)
    -- move the MPC screen window (and our window follows it) by 8 (Shift + arrows)
    local t = tui_aperture()
    local d = aperture()
    local target = t or d
    if not target then return end
    if dir == "up" then pcall(function() target.BankUp(1) end)
    elseif dir == "down" then pcall(function() target.BankDown(1) end)
    elseif dir == "left" then pcall(function() target.BankLeft(1) end)
    elseif dir == "right" then pcall(function() target.BankRight(1) end)
    end
    sync_with_tui()
    setup_aperture(false)
end

local function a_move(dir)
    -- move the MPC screen window (and our window follows it) by 1 (base cursor arrows)
    local t = tui_aperture()
    local d = aperture()
    local target = t or d
    if not target then return end
    if dir == "up" then pcall(function() target.MoveUp(1) end)
    elseif dir == "down" then pcall(function() target.MoveDown(1) end)
    elseif dir == "left" then pcall(function() target.MoveLeft(1) end)
    elseif dir == "right" then pcall(function() target.MoveRight(1) end)
    end
    sync_with_tui()
    setup_aperture(false)
end

local function trigger_clip(col, row)
    -- if the clip at (col,row) is already playing / about to play, stop the track's clips;
    -- otherwise trigger it.  Engine state comes from our aperture (local coords 0..7).
    local playing = false
    local d = aperture()
    if d and ap_ok then
        local ok, cp = pcall(function() return d.clipProperties[col][row] end)
        if ok and cp then
            local st = prop(cp, "State")
            if st == 4 or st == 3 then playing = true end
        end
    end
    if playing then
        a_stop_track(col)
    else
        a_trigger_clip(col, row)
    end
end

local function on_pad_press(note)
    -- Right column first: its notes (19..89, ending in 9) overlap the grid range 11..88.
    if note >= 19 and note <= 89 and (note % 10) == 9 then
        local idx = math.floor(note / 10) - 1
        if idx >= 0 and idx <= 7 then
            if shift then
                shiftUsed = true
                a_select_track(idx)
            else
                toggle_row(7 - idx)   -- note 89 -> row 0 ... note 19 -> row 7
            end
            return true
        end
    end
    if note >= 11 and note <= 88 then
        local mod = note % 10
        if mod >= 1 and mod <= 8 then
            local col = mod - 1
            local lp_row = math.floor(note / 10) - 1
            if col >= 0 and col <= 7 and lp_row >= 0 and lp_row <= 7 then
                local row = FLIP_ROWS and (7 - lp_row) or lp_row
                if shift then
                    shiftUsed = true
                    a_select_clip(col, row)
                else
                    trigger_clip(col, row)
                end
                return true
            end
        end
    end
    return false
end

local function on_shift_top(cc)
    -- Shift + top row button (Mixer held)
    if cc == 104 then a_bank("up")
    elseif cc == 105 then a_bank("down")
    elseif cc == 106 then a_bank("left")
    elseif cc == 107 then a_bank("right")
    elseif cc == 108 then pcall(function() mpc.clipMatrix.StopAllClips() end)
    elseif cc == 109 then pcall(function() mpc.sequencer.TogglePlay() end)
    elseif cc == 110 then pcall(function() mpc.commandManager.Undo() end)
    end
end

-- ---------------------------------------------------------------- mappings --
local function add_mappings()
    local m = launchpadMk2.mappings
    if not m or not m.script then return end
    for i = 11, 88 do
        local mod = i % 10
        if mod >= 1 and mod <= 8 then
            pcall(function() m.script.AddNoteToScript(CH, i) end)
        end
    end
    for idx = 0, 7 do
        pcall(function() m.script.AddNoteToScript(CH, 19 + 10 * idx) end)
    end
    for cc = 104, 111 do
        pcall(function() m.script.AddCCToScript(CH, cc) end)
    end
end

local function remove_mappings()
    local m = launchpadMk2.mappings
    if not m or not m.script then return end
    for i = 11, 88 do
        local mod = i % 10
        if mod >= 1 and mod <= 8 then
            pcall(function() m.script.RemoveNoteToScript(CH, i) end)
        end
    end
    for idx = 0, 7 do
        pcall(function() m.script.RemoveNoteToScript(CH, 19 + 10 * idx) end)
    end
    for cc = 104, 111 do
        pcall(function() m.script.RemoveCCToScript(CH, cc) end)
    end
end

-- ---------------------------------------------------------------- lifecycle -
local function onload()
    tick = 0
    ap_ok = false
    ledCache = {}
    lastErr = nil
    shift = false
    shiftUsed = false
    add_mappings()
    -- Session layout (0) + all LEDs off, then first full refresh
    pcall(function()
        launchpadMk2.midiOut.SendMIDISysex(SYSEX_HDR .. string.char(CMD_LAYOUT, 0), 0)
    end)
    clear_all_leds()
    setup_aperture(true)
    pcall(function() launchpadMk2.timer.Start(TICK_MS) end)
    update_leds()
    pcall(function() mpc.ui.ShowTUIFeedback("Launchpad MK2: clip matrix ready") end)
    print("launchpadMk2: OnLoad")
end

function launchpadMk2.OnLoad()
    local ok, err = pcall(onload)
    if not ok then log_err("OnLoad", err) end
end

function launchpadMk2.OnUnload()
    pcall(function() launchpadMk2.timer.Stop() end)
    remove_mappings()
    clear_all_leds()
    -- hand the aperture back to the TUI
    pcall(function()
        local d = aperture()
        if d then
            d.SetColumns(8)
            d.SetRows(8)
            d.SetFollowsTUI(true)
        end
    end)
    print("launchpadMk2: OnUnload")
end

-- ---------------------------------------------------------------- handlers --
function launchpadMk2.HandleMIDINoteOn(channel, note, velocity)
    if channel ~= CH then return end
    if velocity <= 0 then return end   -- Launchpad sends note-on velocity 0 on release
    local ok, err = pcall(on_pad_press, note)
    if not ok then log_err("note", err) end
    local ok2, err2 = pcall(update_leds)
    if not ok2 then log_err("led", err2) end
end

function launchpadMk2.HandleMIDINoteOff(channel, note, velocity)
end

function launchpadMk2.HandleMIDICC(channel, cc, value)
    if channel ~= CH then return end
    if cc == SHIFT_CC then
        if value > 0 then
            shift = true
            shiftUsed = false
        else
            local tapRow7 = shift and not shiftUsed
            shift = false
            shiftUsed = false
            if tapRow7 then pcall(function() a_trigger_row(7) end) end
        end
        pcall(update_leds)
        return
    end
    if value <= 0 then return end
    if cc < 104 or cc > 110 then return end
    if shift then
        shiftUsed = true
        local ok, err = pcall(on_shift_top, cc)
        if not ok then log_err("shift", err) end
    elseif cc <= 107 then
        local dirs = { [104] = "up", [105] = "down", [106] = "left", [107] = "right" }
        local ok, err = pcall(a_move, dirs[cc])
        if not ok then log_err("move", err) end
    else
        pcall(function() a_trigger_row(cc - 104) end)
    end
    pcall(update_leds)
end

function launchpadMk2.HandleMIDISysex(bytes)
end

function launchpadMk2.HandleTimer()
    tick = tick + 1
    local ok, err = pcall(function()
        if not ap_ok or (tick % 8) == 1 then
            setup_aperture(tick == 1)
        end
        update_leds()
    end)
    if not ok then log_err("timer", err) end
end
