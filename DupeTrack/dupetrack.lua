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
--   5. mutes the duplicate's events (Track Mute screen, EVENT mode) so the
--      source and the copy do not sound twice in a live ambient. This uses
--      MPC's own "Mute Events" toggle (the MIDI icon on the track's pad), not
--      the audio Mute property.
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
-- The 3.11 Track Mute page puts normal tracks 0..15 on the 16 pads T01..T16
-- (4x4 grid on the right; 1280x800 screen) and the EVENT/AUDIO tabs at the
-- top. The pads are tapped through the control-surface simulation; the EVENT
-- tab through the touch-UI pointer. This is the only route: the scripting API
-- exposes neither the per-clip event-mute flag nor a setter for the mute type.
local TRACK_MUTE_EVENT_X, TRACK_MUTE_EVENT_Y = 633, 53
local function syncThreads()
    pcall(function() mpc.engine.SyncThreads() end)
end
local function tuiClick(x, y)
    pcall(function()
        mpc.tui.MouseDown(x, y)
        mpc.tui.MouseUp(x, y)
    end)
end
local function muteEventsOnDuplicate(idx)
    if idx < 0 or idx > 15 then
        log(string.format("event mute skipped: track index %d is beyond pad T16", idx))
        return false
    end
    local prevMode = nil
    pcall(function() prevMode = mpc.engineMode.CurrentMode.value end)
    local ok, err = pcall(function()
        mpc.engineMode.RequestModeChange("Track Mute")
        syncThreads()
        local mode = ""
        pcall(function() mode = mpc.engineMode.CurrentMode.value end)
        if mode ~= "Track Mute" then error("could not open Track Mute mode (current: " .. tostring(mode) .. ")") end
        tuiClick(TRACK_MUTE_EVENT_X, TRACK_MUTE_EVENT_Y)   -- select the EVENT (MIDI) mute type
        syncThreads()
        mpc.controlSurface.pads.Tap(idx + 1)              -- pad T01..T16 = track 0..15
        syncThreads()
    end)
    if prevMode and prevMode ~= "" and prevMode ~= "Track Mute" then
        pcall(function() mpc.engineMode.RequestModeChange(prevMode) end)
        syncThreads()
    end
    if not ok then log("event mute failed: " .. tostring(err)) end
    return ok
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
    local muted = muteEventsOnDuplicate(dst)
    log(string.format("done: %s, %d event(s) on %q (%q), duplicate event-muted=%s", allOk and "OK" or "INCOMPLETE",
        copied, tostring(trackName(dst)), tostring(trackType(dst)), tostring(muted)))

    if allOk then
        pcall(function()
            mpc.ui.ShowTUIFeedback("DupeTrack: " .. dstName .. " copied with MIDI (" .. tostring(copied) .. " events), events muted")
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
local pendingCheck, timerBusy, busy = nil, false, false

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
                busy = false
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
end

function dupetrack.HandleMIDINoteOn(channel, note, velocity) end
function dupetrack.HandleMIDINoteOff(channel, note, velocity) end
function dupetrack.HandleMIDICC(channel, cc, value) end
function dupetrack.HandleMIDISysex(sysexChars) end
