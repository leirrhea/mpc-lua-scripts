-------------------------------------------------------------------------------
-- dupetrack.lua
-- MPC OS 3.11: make MPC's own Duplicate Track also copy the track's MIDI.
--
-- Stock Duplicate Track copies the track (program, mixer, routing) and inserts
-- the copy after the source named "<source>-<n>", but its clips are empty.
-- mpc.clipMatrix.CopyClip() does not copy these arrangement clips on 3.11,
-- so this script:
--   1. listens to normalTracks.Count changing (the new slot is still empty
--      during the change, so the work is deferred ~200 ms in the timer);
--   2. finds the source track: the track that was selected when the duplicate
--      was made, else the track just before the new one, else the nearest
--      track of the same type sharing the base name ("MIDI 002-1" and
--      "MIDI 002-4" share base "MIDI 002");
--   3. if the source has clip events: saves the source track with
--      mpc.project.SaveTrack() and loads that file onto the current
--      (duplicate) track with mpc.project.LoadTrack(path, true, true).
--      LoadTrack replaces the current track in place with the saved track:
--      program, all arrangement clips (every sequence) and shared clips,
--      with every event at its original time. It then restores the
--      duplicate's track name and row-0 clip name;
--   4. verifies every clip row's event count matches the source;
--   5. mutes the duplicate's events (Track Mute screen, EVENT mode; the
--      screen's A-H groups cover T01..T128) so the source and the copy do
--      not sound twice in a live ambient. It reads the duplicate's Track Mute
--      pad LED state (unmuted = green or another track colour, already
--      event-muted = orange/off) in a timer-stepped sequence and toggles the
--      pad only when unmuted, so plugin copies stay muted even when the source
--      was already event-muted (MIDI copies start unmuted). This uses MPC's
--      own "Mute Events" state (the MIDI icon on the track's pad), not the
--      audio Mute property.
--
-- Requirements: MPC OS 3.11 or later. On standalone, turn on
-- Preferences > Enhancements > UNVERIFIED CONTROLLER SCRIPTS.
-- After changing this script, reload scripts by toggling that preference
-- off and on. On desktop, Tools > Reload Controller Scripts.
--
-- Note: SaveTrack + LoadTrack run on MPC's main thread and take a few
-- seconds on a busy track; the UI pauses while the MIDI is copied.
-------------------------------------------------------------------------------

local DEVICE = "dupetrack"
local SETTLE_MS = 200
local busy = false
local muteJob = nil
-- SaveTrack needs a writable drive; the first path that accepts the save wins.
local TMP_CANDIDATES = {
    "/storage/dupetrack_tmp.xtk",
    "/nvme/dupetrack_tmp.xtk",
    "/sdcard/dupetrack_tmp.xtk",
    "/data/dupetrack_tmp.xtk",
}

---------------------------------------------------------------------------
-- small helpers
---------------------------------------------------------------------------
local function log(s)
    print("dupetrack: " .. tostring(s))
end

local function normalCount()
    local ok, v = pcall(function() return mpc.tracks.normalTracks.Count.value end)
    return ok and v or -1
end

local function trackName(i)
    local ok, v = pcall(function() return mpc.tracks.normalTracks[i].Name.value end)
    return ok and v or nil
end

local function trackType(i)
    local ok, v = pcall(function() return mpc.tracks.normalTracks[i].Type.value end)
    return ok and v or nil
end

local function trackInfo(i)
    return string.format("[%d] %q (%s)", i, tostring(trackName(i)), tostring(trackType(i)))
end

local function currentIndex()
    local ok, v = pcall(function() return mpc.tracks.currentTrack.Index.value end)
    return ok and v or nil
end

local function snapshotNames()
    local t = {}
    for i = 0, normalCount() - 1 do t[#t + 1] = trackName(i) or "" end
    return t
end

local function hasClip(col, row)
    local ok, v = pcall(function() return mpc.clipMatrix.HasClip(col, row) end)
    return ok and v == true
end

local function clipRows()
    local ok, v = pcall(function() return mpc.clipMatrix.GetRows() end)
    return ok and type(v) == "number" and v or 0
end

-- Select a clip and return its event count; -1 = no clip, -2 = error.
local function clipEventCount(col, row)
    if not hasClip(col, row) then return -1 end
    pcall(function() mpc.clipMatrix.SelectClip(col, row) end)
    local ok, n = pcall(function() return mpc.clipMatrix.selectedClip.events.GetSize() end)
    if ok and type(n) == "number" then return n end
    return -2
end

-- Mute the duplicate's MIDI events via MPC's Track Mute screen in EVENT mode.
-- The 3.11 Track Mute page puts normal tracks on eight 16-track groups A..H:
-- the left bank buttons switch groups (A = T01..T16, B = T17..T32, ...,
-- H = T113..T128) and the 16 pads T01..T16 in the current group map to
-- hardware pads 1..16 (4x4 grid on the right; 1280x800 screen). Tracks 0..15,
-- 16..31, ... are one group each, so bank = floor(idx / 16) and the pad is
-- (idx % 16) + 1. The pads are tapped through the control-surface simulation;
-- the EVENT tab and the bank buttons through the touch-UI pointer. This is
-- the only route: the scripting API exposes neither the per-clip event-mute
-- flag nor a setter for the mute type.
local TRACK_MUTE_EVENT_X, TRACK_MUTE_EVENT_Y = 633, 53
-- Left-side group buttons A..H on the Track Mute page (button centres).
local TRACK_MUTE_BANKS = {
    {140, 204},  -- A: T01..T16
    {279, 204},  -- B: T17..T32
    {140, 354},  -- C: T33..T48
    {279, 354},  -- D: T49..T64
    {140, 504},  -- E: T65..T80
    {279, 504},  -- F: T81..T96
    {140, 656},  -- G: T97..T112
    {279, 656},  -- H: T113..T128
}
local function syncThreads()
    pcall(function() mpc.engine.SyncThreads() end)
end
local function tuiClick(x, y)
    pcall(function()
        mpc.tui.MouseDown(x, y)
        mpc.tui.MouseUp(x, y)
    end)
end
-- On the Track Mute screen in EVENT mode the pad LED shows the event-mute
-- state: unmuted is steady green (#406600); event-muted pulses orange
-- (#ff7700) / off (#000000). Return "unmuted", "muted", "off" or
-- "other:<hex>". After a mode/tab/group change the page needs a few frames
-- before the LEDs show the new state, so the state is read in a timer-driven
-- sequence with a settle delay per step (never a busy wait).
local function padLedState(pad)
    local rgb = nil
    local rgbOk, str = pcall(function() return mpc.controlSurface.pads.LightRGBColor(pad) end)
    if rgbOk and type(str) == "string" and str ~= "" then rgb = str:upper() end

    local colour = nil
    local colOk, col = pcall(function() return mpc.controlSurface.pads[pad - 1].Colour.value end)
    if colOk and type(col) == "number" then
        local low = col % 0x1000000
        if low < 0 then low = low + 0x1000000 end
        colour = low
    end

    local function has(h, needle)
        return h ~= nil and h:find(needle, 1, true) ~= nil
    end
    if has(rgb, "406600") or colour == 0x406600 then return "unmuted" end
    if has(rgb, "FF7700") or colour == 0xFF7700 then return "muted" end

    local shown = rgb or (colour ~= nil and string.format("%06X", colour) or nil)
    if shown == nil then return "off" end
    local digits = shown:gsub("[^0-9A-F]", "")
    if #digits >= 6 and digits:sub(-6) == "000000" then return "off" end
    return "other:" .. shown
end

local MUTE_TICK = 100
local MUTE_OPEN_MS = 120
local MUTE_TAB_MS = 180
local MUTE_BANK_MS = 80
local MUTE_OTHER_TICKS = 2    -- unmuted pads can show a non-green track colour (e.g. blue)
local MUTE_SAMPLE_TICKS = 8   -- fallback window when the LED is only off

local function restoreModeForMute(j)
    if j and j.prevMode and j.prevMode ~= "" and j.prevMode ~= "Track Mute" then
        pcall(function() mpc.engineMode.RequestModeChange(j.prevMode) end)
        syncThreads()
    end
end

local function tapMutePad(j, why)
    log(string.format("event mute state %s for track index %d; toggling pad %d", why, j.idx, j.pad))
    mpc.controlSurface.pads.Tap(j.pad)                -- pad 1..16 in this group
    syncThreads()
    j.phase = "aftertap"
    return 100
end

local function advanceMuteJob()
    local j = muteJob
    if j == nil then return nil end

    if j.phase == "open" then
        local mode = ""
        pcall(function() mode = mpc.engineMode.CurrentMode.value end)
        if mode ~= "Track Mute" then
            log("event mute failed: could not open Track Mute mode (current: " .. tostring(mode) .. ")")
            restoreModeForMute(j)
            muteJob = nil
            busy = false
            return nil
        end
        tuiClick(TRACK_MUTE_EVENT_X, TRACK_MUTE_EVENT_Y)   -- select the EVENT (MIDI) mute type
        j.phase = "tab"
        return MUTE_TAB_MS
    end

    if j.phase == "tab" then
        local b = TRACK_MUTE_BANKS[j.bank + 1]
        tuiClick(b[1], b[2])                              -- select track group A..H
        j.phase = "sample"
        j.samples = 0
        j.lastState = "off"
        return MUTE_BANK_MS
    end

    if j.phase == "sample" then
        local st = padLedState(j.pad)                     -- muted copies inherit source state
        if st == "unmuted" then
            return tapMutePad(j, st)
        end
        if st == "muted" then
            log(string.format("track index %d (pad %d, group %s) is already event-muted; leaving it on",
                j.idx, j.pad, string.char(65 + j.bank)))
            restoreModeForMute(j)
            muteJob = nil
            busy = false
            return nil
        end
        if st ~= "off" then
            j.lastState = st
            if st:sub(1, 6) == "other:" then
                j.otherSamples = (j.otherSamples or 0) + 1
                if j.otherSamples >= MUTE_OTHER_TICKS then
                    return tapMutePad(j, "unmuted " .. st)
                end
            end
        end
        j.samples = j.samples + 1
        if j.samples >= MUTE_SAMPLE_TICKS then
            local last = j.lastState
            if last == "muted" then
                log(string.format("track index %d (pad %d, group %s) is already event-muted; leaving it on",
                    j.idx, j.pad, string.char(65 + j.bank)))
                restoreModeForMute(j)
                muteJob = nil
                busy = false
                return nil
            end
            if last == "unmuted" then return tapMutePad(j, last) end
            -- no clear LED state: fall back to the old single toggle
            return tapMutePad(j, last)
        end
        return MUTE_TICK
    end

    if j.phase == "aftertap" then
        restoreModeForMute(j)
        log(string.format("track index %d (pad %d, group %s) toggled; event-muted=true",
            j.idx, j.pad, string.char(65 + j.bank)))
        muteJob = nil
        busy = false
        return nil
    end

    restoreModeForMute(j)
    muteJob = nil
    busy = false
    return nil
end

-- Start the Track Mute sequence; advanceMuteJob() is driven by the timer.
local function beginMuteEvents(idx)
    local bank = math.floor(idx / 16)
    local pad = (idx % 16) + 1
    if idx < 0 or bank >= #TRACK_MUTE_BANKS then
        log(string.format("event mute skipped: track index %d is beyond track group H (T128)", idx))
        return false
    end
    local prevMode = nil
    pcall(function() prevMode = mpc.engineMode.CurrentMode.value end)
    muteJob = { idx = idx, bank = bank, pad = pad, prevMode = prevMode, phase = "open", samples = 0, lastState = "off" }
    local ok, err = pcall(function()
        mpc.engineMode.RequestModeChange("Track Mute")
        syncThreads()
    end)
    if not ok then
        log("event mute failed to open Track Mute: " .. tostring(err))
        restoreModeForMute(muteJob)
        muteJob = nil
        return false
    end
    log(string.format("event mute: opening Track Mute for track index %d (pad %d, group %s)",
        idx, pad, string.char(65 + bank)))
    return true
end

---------------------------------------------------------------------------
-- which track was duplicated?
---------------------------------------------------------------------------
local function isDuplicateName(newName, srcName)
    if type(newName) ~= "string" or type(srcName) ~= "string" or srcName == "" then return false end
    if newName == srcName then return true end
    return newName:sub(1, #srcName + 1) == srcName .. "-"
end

-- MPC numbers duplicates from the base name: duplicating "MIDI 002-1" can
-- give "MIDI 002-4" (not "MIDI 002-1-1"), so a trailing "-<digits>" is ignored
-- when deciding whether two names belong together.
local function baseName(name)
    if type(name) ~= "string" then return "" end
    return (name:gsub("%-%d+$", ""))
end

local function isRelatedName(newName, srcName)
    if isDuplicateName(newName, srcName) then return true end
    local bn, bs = baseName(newName), baseName(srcName)
    return bn ~= "" and bn == bs
end

-- preferred: the track index that was current when the count changed.
local function findDuplicateSource(dst, preferred)
    local newName, newType = trackName(dst), trackType(dst)
    if newName == nil or newName == "" then return nil end
    local function related(i)
        if i == nil or i == dst or i < 0 or i >= normalCount() then return false end
        local nm = trackName(i)
        if nm == nil or nm == "" then return false end
        return trackType(i) == newType and isRelatedName(newName, nm)
    end
    if related(preferred) then return preferred end              -- the selected track is the source
    if related(dst - 1) then return dst - 1 end                  -- MPC inserts the copy after it
    local best, bestScore = nil, -1
    for i = 0, normalCount() - 1 do
        if i ~= dst and trackType(i) == newType then
            local nm = trackName(i)
            if nm and nm ~= "" and isRelatedName(newName, nm) then
                local score = #nm * 100 - math.abs(i - dst)
                if score > bestScore then best, bestScore = i, score end
            end
        end
    end
    return best
end

-- Indices in newNames whose name did not occur in oldNames.
local function addedByNames(oldNames, newNames)
    local oldCounts = {}
    for _, n in ipairs(oldNames) do oldCounts[n] = (oldCounts[n] or 0) + 1 end
    local seen, out = {}, {}
    for i, n in ipairs(newNames) do
        seen[n] = (seen[n] or 0) + 1
        if seen[n] > (oldCounts[n] or 0) then out[#out + 1] = i - 1 end
    end
    return out
end

---------------------------------------------------------------------------
-- the MIDI copy
---------------------------------------------------------------------------
local function saveSourceTrack(name)
    for _, path in ipairs(TMP_CANDIDATES) do
        local ok, res = pcall(function() return mpc.project.SaveTrack(name, path) end)
        if ok and res == true then return path end
        log(string.format("SaveTrack(%q, %q) failed: %s", name, path, tostring(res)))
    end
    return nil
end

local function applyDuplicateFix(src, dst)
    local srcName, dstName = trackName(src), trackName(dst)
    if srcName == nil or dstName == nil or trackType(src) ~= trackType(dst) then
        log(string.format("skip: tracks changed under us (src=%d dst=%d)", src, dst))
        return false
    end

    -- how much MIDI does the source have?
    local rows = clipRows()
    local srcEvents, total = {}, 0
    for r = 0, rows - 1 do
        srcEvents[r] = clipEventCount(src, r)
        if srcEvents[r] > 0 then total = total + srcEvents[r] end
    end
    log(string.format("duplicate %d (%s) -> %d (%s), %d clip event(s)", src, trackInfo(src), dst, trackInfo(dst), total))
    if total == 0 then
        log("source has no clip events; stock duplicate left as it is")
        return true
    end

    -- LoadTrack loads into the current track: make the duplicate current.
    local ci = currentIndex()
    if ci ~= dst then
        pcall(function() mpc.clipMatrix.SelectTrack(dst) end)
        ci = currentIndex()
        if ci ~= dst then pcall(function() mpc.tracks.SetCurrentTrack(dstName) end) end
        ci = currentIndex()
    end
    if ci ~= dst then
        log("could not select the duplicate track; nothing copied")
        return false
    end

    pcall(function() mpc.ui.ShowTUIFeedback("DupeTrack: copying MIDI to " .. dstName .. "...") end)

    local tmp = saveSourceTrack(srcName)
    if tmp == nil then
        log("could not save the source track")
        return false
    end
    local okLoad, resLoad = pcall(function() return mpc.project.LoadTrack(tmp, true, true) end)
    if not okLoad or resLoad ~= true then
        log(string.format("LoadTrack(%q) failed: %s", tmp, tostring(resLoad)))
        return false
    end

    -- the saved track is named after the temp file: restore the duplicate's name
    pcall(function() mpc.tracks.currentTrack.Name.value = dstName end)
    if trackName(dst) ~= dstName then pcall(function() mpc.clipMatrix.SetTrackName(dst, dstName) end) end
    -- row-0 arrangement clip follows the track name, as MPC's duplicate names it
    if hasClip(dst, 0) then pcall(function() mpc.clipMatrix.SetClipName(dst, 0, dstName) end) end

    local allOk, copied = true, 0
    for r = 0, clipRows() - 1 do
        local n = clipEventCount(dst, r)
        if n ~= srcEvents[r] then allOk = false end
        if n > 0 then copied = copied + n end
        log(string.format("row %d: source=%s copy=%s %s", r, tostring(srcEvents[r]), tostring(n),
            (n == srcEvents[r]) and "OK" or "MISMATCH"))
    end
    if hasClip(dst, 0) then pcall(function() mpc.clipMatrix.SelectClip(dst, 0) end) end
    -- LoadTrack replaced the duplicate with the source's state; mute its events now.
    local muteStarted = beginMuteEvents(dst)
    log(string.format("done: %s, %d event(s) on %q (%q), event mute %s", allOk and "OK" or "INCOMPLETE",
        copied, tostring(trackName(dst)), tostring(trackType(dst)), tostring(muteStarted)))

    if allOk then
        pcall(function()
            local msg = "DupeTrack: " .. dstName .. " copied with MIDI (" .. tostring(copied) .. " events)"
            if muteStarted then
                msg = msg .. ", muting events..."
            else
                msg = msg .. ", event mute could not start"
            end
            mpc.ui.ShowTUIFeedback(msg)
        end)
    else
        pcall(function() mpc.ui.ShowTUIFeedback("DupeTrack: " .. dstName .. " MIDI copy incomplete") end)
    end
    return allOk
end

---------------------------------------------------------------------------
-- listeners and deferred check
---------------------------------------------------------------------------
local lastCount, lastNames, lastCurrentIdx = nil, nil, nil
local pendingCheck, timerBusy = nil, false

local function onTracksCount(count)
    if busy then return end
    local old = lastCount
    lastCount = count
    if old == nil then lastNames = snapshotNames(); return end
    if type(count) == "number" and count ~= old then
        pendingCheck = { oldNames = lastNames or snapshotNames(), oldCount = old, oldCurrentIdx = lastCurrentIdx }
        if not timerBusy then
            timerBusy = true
            dupetrack.timer.Start(SETTLE_MS)
        end
    end
end

local function onCurrentIndex(idx)
    if type(idx) == "number" and idx >= 0 then lastCurrentIdx = idx end
end

function dupetrack.HandleTimer()
    dupetrack.timer.Stop()
    if muteJob ~= nil then
        local delay = advanceMuteJob()
        if muteJob ~= nil and type(delay) == "number" then
            timerBusy = true
            dupetrack.timer.Start(delay)
        else
            timerBusy = false
        end
        return
    end
    timerBusy = false
    local pc = pendingCheck
    pendingCheck = nil
    if pc == nil then return end
    local ok, err = pcall(function()
        local newNames = snapshotNames()
        local nt = normalCount()
        if type(pc.oldCount) ~= "number" or nt <= pc.oldCount then
            lastNames = newNames
            return
        end
        local added = addedByNames(pc.oldNames, newNames)
        if #added ~= 1 then
            -- Project load adds many tracks at once; only one new track is a duplicate command.
            log(string.format("%d tracks added at once (project load?); ignored", #added))
            lastNames = newNames
            lastCount = normalCount()
            return
        end
        for _, dst in ipairs(added) do
            local src = findDuplicateSource(dst, pc.oldCurrentIdx)
            if src == nil then
                log(string.format("new track %d (%s) is not a duplicate; ignored", dst, trackInfo(dst)))
            else
                busy = true
                local okFix, errFix = pcall(applyDuplicateFix, src, dst)
                if muteJob ~= nil then
                    timerBusy = true
                    dupetrack.timer.Start(MUTE_OPEN_MS)
                else
                    busy = false
                end
                if not okFix then log("copy error: " .. tostring(errFix)) end
            end
        end
        lastNames = snapshotNames()
        lastCount = normalCount()
        local ci = currentIndex()
        if ci ~= nil then lastCurrentIdx = ci end
    end)
    if not ok then log("deferred check error: " .. tostring(err)) end
end

local function registerListeners()
    lastCount = normalCount()
    lastNames = snapshotNames()
    lastCurrentIdx = currentIndex()
    pendingCheck, timerBusy, busy = nil, false, false
    pcall(function() mpc.tracks.normalTracks.Count:listen(onTracksCount, DEVICE) end)
    pcall(function() mpc.tracks.currentTrack.Index:listen(onCurrentIndex, DEVICE) end)
end

local function unregisterListeners()
    pcall(function() mpc.tracks.normalTracks.Count:stopListening(DEVICE) end)
    pcall(function() mpc.tracks.currentTrack.Index:stopListening(DEVICE) end)
    pendingCheck = nil
end

---------------------------------------------------------------------------
-- lifecycle (all seven callbacks are required by MPC)
---------------------------------------------------------------------------
function dupetrack.OnLoad()
    registerListeners()
    pcall(function() mpc.ui.ShowTUIFeedback("DupeTrack: ready") end)
    log("ready")
end

function dupetrack.OnUnload()
    unregisterListeners()
    dupetrack.timer.Stop()
    timerBusy = false
    busy = false
    muteJob = nil
end

function dupetrack.HandleMIDINoteOn(channel, note, velocity) end
function dupetrack.HandleMIDINoteOff(channel, note, velocity) end
function dupetrack.HandleMIDICC(channel, cc, value) end
function dupetrack.HandleMIDISysex(sysexChars) end
