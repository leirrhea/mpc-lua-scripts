-- Offline behaviour tests for DupeTrack with a fake MPC scripting host.
-- Run from the repository root: lua5.4 tests/dupetrack_test.lua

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

local function prop(v)
  return {
    value = v,
    listener = nil,
    listen = function(self, cb) self.listener = cb end,
    stopListening = function(self) self.listener = nil end,
  }
end

local function track(name, typ, events, muted)
  return { name = name, typ = typ, events = events or { [0] = 0 }, muted = muted == true }
end

local function setup(opts)
  opts = opts or {}
  local tracks = opts.tracks
  if not tracks then
    tracks = {
      track("Drum 001", "Drum", { [0] = 3 }, false),
      track("Plugin 001", "Plugin", { [0] = 5 }, false),
    }
  end
  local env = { tracks = tracks, clicks = {}, taps = {}, feedback = {}, modeChanges = {}, bank = 0, eventClicked = false }
  local normal, countProp = {}, prop(#tracks)
  local currentTrack = { Index = prop(opts.current or 0), Name = nil }
  for i, t in ipairs(tracks) do
    local idx = i - 1
    normal[idx] = { Name = prop(t.name), Type = prop(t.typ) }
  end
  local function setCurrent(idx)
    currentTrack.Index.value = idx
    currentTrack.Name = normal[idx] and normal[idx].Name or prop("")
  end
  setCurrent(opts.current or 0)

  local savedTrack, selectedCol, selectedRow = nil, 0, 0
  local currentMode = opts.mode or "Main Mode"
  local pads = {}
  local function trackForPad(pad)
    local idx = env.bank * 16 + pad - 1
    return tracks[idx + 1], idx
  end
  local function padColor(pad)
    local t, idx = trackForPad(pad)
    if not t then return "#000000" end
    if t.muted then return opts.mutedColor or "#FF7700" end
    return opts.unmutedColor or "#406600"
  end

  local mpc = {
    engine = { SyncThreads = function() end },
    tracks = {
      normalTracks = setmetatable({ Count = countProp }, {
        __index = function(_, k)
          if type(k) == "number" then return normal[k] end
        end,
      }),
      currentTrack = currentTrack,
      SetCurrentTrack = function(name)
        for i, t in ipairs(tracks) do if t.name == name then setCurrent(i - 1); return true end end
        return false
      end,
    },
    clipMatrix = {
      GetRows = function() return opts.rows or 1 end,
      HasClip = function(col, row)
        return tracks[col + 1] ~= nil and tracks[col + 1].events[row] ~= nil
      end,
      SelectClip = function(col, row) selectedCol, selectedRow = col, row end,
      SelectTrack = function(col) if tracks[col + 1] then setCurrent(col) end end,
      SetTrackName = function(col, name) if normal[col] then normal[col].Name.value = name end end,
      SetClipName = function() end,
      selectedClip = { events = { GetSize = function()
        local t = tracks[selectedCol + 1]
        return t and t.events[selectedRow] or 0
      end } },
    },
    project = {
      SaveTrack = function(name, path)
        for _, t in ipairs(tracks) do
          if t.name == name then savedTrack = t; return true end
        end
        return false
      end,
      LoadTrack = function(path, loadClips, loadArrange)
        local dst = tracks[currentTrack.Index.value + 1]
        if not dst or not savedTrack then return false end
        for r, n in pairs(savedTrack.events) do dst.events[r] = n end
        -- MPC copies the source's event-mute state for plugin tracks; MIDI copies start unmuted.
        if savedTrack.typ == "MIDI" then dst.muted = false else dst.muted = savedTrack.muted end
        return true
      end,
    },
    engineMode = {
      CurrentMode = prop(currentMode),
      RequestModeChange = function(name)
        currentMode = name
        mpc.engineMode.CurrentMode.value = name
        env.modeChanges[#env.modeChanges + 1] = name
      end,
    },
    tui = {
      MouseDown = function(x, y) env.clickDown = { x, y } end,
      MouseUp = function(x, y)
        env.clicks[#env.clicks + 1] = { x, y }
        if x == 633 and y == 53 then env.eventClicked = true end
        local banks = { {140,204}, {279,204}, {140,354}, {279,354}, {140,504}, {279,504}, {140,656}, {279,656} }
        for b, xy in ipairs(banks) do
          if x == xy[1] and y == xy[2] then env.bank = b - 1 end
        end
      end,
    },
    controlSurface = { pads = pads },
    ui = { ShowTUIFeedback = function(msg) env.feedback[#env.feedback + 1] = msg end },
  }
  pads.LightRGBColor = padColor
  pads.Tap = function(pad)
    local t, idx = trackForPad(pad)
    env.taps[#env.taps + 1] = { track = idx, pad = pad, bank = env.bank }
    if t then t.muted = not t.muted end
  end
  for i = 0, 15 do pads[i] = { Colour = prop(0) } end

  local timerState = { scheduled = nil, starts = 0, stops = 0 }
  env.timer = timerState
  env.countListener = nil
  env.indexListener = nil
  countProp.listen = function(self, cb) env.countListener = cb end
  currentTrack.Index.listen = function(self, cb) env.indexListener = cb end

  _G.mpc = mpc
  _G.dupetrack = {
    timer = {
      Start = function(ms) timerState.scheduled = ms; timerState.starts = timerState.starts + 1 end,
      Stop = function() timerState.stops = timerState.stops + 1 end,
    },
  }
  dofile("DupeTrack/dupetrack.lua")
  dupetrack.OnLoad()

  env.tracksRef = tracks
  env.countProp = countProp
  env.runTimer = function(maxSteps)
    local steps = 0
    while timerState.scheduled ~= nil do
      timerState.scheduled = nil
      dupetrack.HandleTimer()
      steps = steps + 1
      if steps > (maxSteps or 100) then fail("timer did not settle") end
    end
    return steps
  end
  env.duplicate = function(srcIdx, newName, muted)
    local src = tracks[srcIdx + 1]
    local t = track(newName or (src.name .. "-1"), src.typ, { [0] = 0 }, muted == true)
    tracks[#tracks + 1] = t
    local newIdx = #tracks - 1
    normal[newIdx] = { Name = prop(t.name), Type = prop(t.typ) }
    countProp.value = #tracks
    setCurrent(srcIdx)
    if env.countListener then env.countListener(#tracks) end
    return newIdx
  end
  return env
end

-- 1. plugin duplicate of an unmuted source, group A
do
  local env = setup()
  local dst = env.duplicate(1, "Plugin 001-1")
  env.runTimer()
  eq(#env.tracksRef, 3, "track count")
  eq(env.tracksRef[dst + 1].muted, true, "duplicate event-muted")
  eq(env.tracksRef[2].muted, false, "source stays unmuted")
  eq(#env.taps, 1, "one pad tap")
  eq(env.taps[1].track, 2, "tapped duplicate track 2")
  eq(env.taps[1].pad, 3, "tapped pad 3")
  eq(env.eventClicked, true, "EVENT tab clicked")
  eq(env.modeChanges[#env.modeChanges], "Main Mode", "restored previous mode")
  eq(env.tracksRef[dst + 1].events[0], 5, "events copied")
  check(string.find(env.feedback[#env.feedback], "copied with MIDI (5 events)", 1, true) ~= nil, "feedback")
  print("ok   plugin duplicate in group A")
end

-- 2. unmuted pad colour that is not green (track colour variant)
do
  local env = setup({ unmutedColor = "#2C0066" })
  local dst = env.duplicate(1, "Plugin 001-1")
  env.runTimer()
  eq(env.tracksRef[dst + 1].muted, true, "duplicate muted with track-colour LED")
  eq(#env.taps, 1, "one tap after other-colour samples")
  print("ok   track-colour unmuted LED")
end

-- 3. plugin duplicate of an already event-muted source (T06 -> T07 in the 8-track test)
do
  local env = setup({ tracks = {
    track("Drum 001", "Drum", { [0] = 0 }),
    track("Plugin 001", "Plugin", { [0] = 1 }),
    track("Plugin 002", "Plugin", { [0] = 1 }),
    track("Plugin 003", "Plugin", { [0] = 1 }),
    track("Plugin 004", "Plugin", { [0] = 1 }),
    track("Plugin 001-5", "Plugin", { [0] = 5 }, true),
  }, current = 5 })
  local dst = env.duplicate(5, "Plugin 001-8", false)
  env.runTimer()
  eq(env.tracksRef[dst + 1].muted, true, "already-muted source stays muted")
  eq(#env.taps, 0, "no tap on already-muted duplicate")
  eq(env.modeChanges[#env.modeChanges], "Main Mode", "mode restored")
  print("ok   already event-muted plugin duplicate")
end

-- 4. T16 -> T17 boundary: source at index 15, duplicate index 16 uses group B pad 1
do
  local tracks = {}
  for i = 0, 15 do tracks[#tracks + 1] = track(string.format("Track %03d", i + 1), "Plugin", { [0] = 2 }, false) end
  local env = setup({ tracks = tracks, current = 15 })
  local dst = env.duplicate(15, "Track 016-1")
  env.runTimer()
  eq(dst, 16, "duplicate index")
  eq(env.bank, 1, "group B selected")
  eq(env.tracksRef[dst + 1].muted, true, "T17 event-muted")
  eq(#env.taps, 1, "one tap")
  eq(env.taps[1].track, 16, "tapped track index 16")
  eq(env.taps[1].pad, 1, "group B pad 1")
  print("ok   T16 -> T17 group B pad 1")
end

-- 5. already-muted source across T17 -> T18 (group B pad 2) stays muted
do
  local tracks = {}
  for i = 0, 16 do
    local muted = (i == 16)
    tracks[#tracks + 1] = track(string.format("Track %03d", i + 1), "Plugin", { [0] = 2 }, muted)
  end
  local env = setup({ tracks = tracks, current = 16 })
  local dst = env.duplicate(16, "Track 017-1")
  env.runTimer()
  eq(dst, 17, "duplicate index")
  eq(env.bank, 1, "group B selected")
  eq(env.tracksRef[dst + 1].muted, true, "T18 stays muted")
  eq(#env.taps, 0, "no tap for already-muted T18")
  print("ok   T17 -> T18 group B already muted")
end

-- 6. MIDI duplicate starts unmuted even if LoadTrack source state differs, and is muted once
do
  local env = setup()
  table.insert(env.tracksRef, track("MIDI 001", "MIDI", { [0] = 4 }, false))
  -- rebuild indexes for the added track through a fresh setup is simpler
  local tracks = env.tracksRef
  local env2 = setup({ tracks = tracks, current = 2 })
  local dst = env2.duplicate(2, "MIDI 001-1")
  env2.runTimer()
  eq(env2.tracksRef[dst + 1].muted, true, "MIDI duplicate muted")
  eq(#env2.taps, 1, "MIDI duplicate tapped once")
  eq(env2.taps[1].track, 3, "track index 3")
  print("ok   MIDI duplicate")
end

-- 7. T128 -> T129 (index 127 -> 128) is beyond group H: skipped, no Track Mute interaction
do
  local tracks = {}
  for i = 0, 127 do tracks[#tracks + 1] = track(string.format("Track %03d", i + 1), "Plugin", { [0] = 2 }, false) end
  local env = setup({ tracks = tracks, current = 127 })
  local dst = env.duplicate(127, "Track 128-1")
  env.runTimer()
  eq(dst, 128, "duplicate index")
  eq(#env.taps, 0, "no tap beyond H")
  eq(#env.modeChanges, 0, "did not open Track Mute beyond H")
  print("ok   T128 -> T129 beyond group H skipped")
end

-- 8. source with no clip events leaves the stock duplicate alone
do
  local env = setup({ tracks = {
    track("Drum 001", "Drum", { [0] = 0 }),
    track("Plugin 001", "Plugin", { [0] = 0 }),
  }, current = 1 })
  local dst = env.duplicate(1, "Plugin 001-1")
  env.runTimer()
  eq(#env.taps, 0, "no tap when source has no events")
  eq(env.tracksRef[dst + 1].muted, false, "stock duplicate left alone")
  print("ok   source with no events ignored")
end

print("all dupetrack tests passed")
