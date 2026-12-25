--!nonstrict
-- Runs the study planner and publishes its plan.
--
-- The planner is `school_mail_events.py --plan` in ~/.config/scripts, which
-- also replans after its daily email check. It plans around noctalia's
-- calendar, which only a plugin can read, so it asks this service for a copy
-- over IPC ("export-calendar <path>") and deletes the copy once it has read
-- it, since noctalia keeps its own event cache encrypted.
--
-- State keys (see shared.luau):
--   plan     the parts of the plan file the other scripts use (see slimmed), republished
--            whenever the file changes
--   status   { running = true, requestId, text, startedMs } while a run is
--            going, then { running = false, requestId, ok, message, finishedMs }
--   command  set by the panel and launcher: { action = "replan", text, notify, requestId },
--            or "pick", "paste", "detach" or "clear-note" for attachments
--   draft, compose  the message being written in the panel, and its attachments
--   options  { model, effort } to plan with, set by the panel and saved to options.json here
--   timer_small  the uid of the block whose timer was shrunk, set by the timer
--   done_blocks  the blocks marked done on the timer, { [uid] = true }
--   changes  the blocks just started, made or changed, until the plan has them that way
--   sync     the last sync asked for in the panel or over IPC, and how it went
--
-- The timer is a [[layer]] this service shows while a block is going on, in the
-- corner the settings pick. It ticks at each block's start and end to show and
-- hide it on time, and hides it while the panel is open. The timer's move button
-- sends "timer-move", and the service covers the screens with the mover layer
-- until it sends where to put the timer down ("timer-place"), or "timer-cancel"
-- or "timer-reset". Where it was put down is kept in timer-position.json until
-- another corner is picked in the settings, and so is the screen, if it was moved
-- to another one.
--
-- The timer's done button sends "done": the block leaves the timer and the panel
-- right away, and a run tells the planner once the time to undo it is over. The
-- blocks marked done are kept in done-blocks.json, so one that couldn't be told
-- goes with the next request instead of getting lost.
--
-- A block's start button sends "start": the block goes on from now for its whole
-- length right away, and once the time to undo it is over, the script moves it in
-- the plan (--start-block, which doesn't ask Claude, so it only takes seconds).
-- A block that was going on stops for good, and later ones in its way wait until
-- it's over. The script also has the block checked
-- against ActivityWatch when it ends, so nothing here has to.
--
-- Attachments are handled here because the panel can't survive it: opening a
-- file picker takes focus, and a panel is destroyed when it loses focus. So the
-- panel closes, the service waits for the picker, and then reopens the panel.
--
-- IPC, for scripts and testing:
--   noctalia msg plugin agokule/study-planner:service all export-calendar <path>
--   noctalia msg plugin agokule/study-planner:service all replan [text]
--   noctalia msg plugin agokule/study-planner:service all options "<model> <effort>"   ("default" for either)
--   noctalia msg plugin agokule/study-planner:service all timer-reset   (back to its corner)
--   noctalia msg plugin agokule/study-planner:service all done   (marks the block going on as done)
--   noctalia msg plugin agokule/study-planner:service all start [uid]   (starts a block early, or the next one)
--   noctalia msg plugin agokule/study-planner:service all new '{"task": "", "title": "…", "notes": "", "minutes": 45}'
--   noctalia msg plugin agokule/study-planner:service all edit '{"uid": "", "start": "17:00", "end": "17:45"}'
--     (starts a block of your own, on a task's ID or something else; changes a block's times, or the next one's)
--   noctalia msg plugin agokule/study-planner:service all sync   (gets the newest plan from iCloud, without replanning)

local shared = require("./shared.luau")

local DAY_MS = 86400000
local EXPORT_PAST_MS = 8 * DAY_MS -- the planner looks back a week
local EXPORT_AHEAD_MS = 35 * DAY_MS -- and four weeks ahead, for deadlines
local EXPORT_WAIT_MS = 90000 -- how long to wait for noctalia's first calendar sync
local RUN_TIMEOUT_MS = 20 * 60000 -- the planner can wait 5 minutes for the email check's lock
local UNDO_MS = 10000 -- how long marking a block done, starting or changing it can be undone before the planner is told
local FAST_TICK_MS = 2000
local SLOW_TICK_MS = 15000
local MAX_ATTACHMENTS = 8 -- school/attachments.py has the same limits
local MAX_FILE_BYTES = 20 * 1024 * 1024

local IMAGE_TYPES = { png = "image/png", jpg = "image/jpeg", webp = "image/webp", gif = "image/gif",
  bmp = "image/bmp", tif = "image/tiff", avif = "image/avif" }
local IMAGE_ORDER = { "png", "jpg", "webp", "gif", "bmp", "tif", "avif" } -- which to take from the clipboard first
-- What the planner can read, for the file picker's filter.
local PICKER_EXTENSIONS = { "png", "jpg", "jpeg", "webp", "gif", "bmp", "tif", "tiff", "avif", "heic", "heif", "pdf", "docx", "txt",
  "md", "csv", "ics", "html" }

local pendingExports = {} -- { path, deadline }
local running = nil -- { requestId, text, reports, notify, startedMs, calendarPath, gone }
-- Blocks marked done on the timer, by uid, from done-blocks.json: { title, date,
-- time, finished, endMs, sendAt, told, failed }. The planner is told at `sendAt`,
-- or with the next request once telling it has `failed`.
local doneBlocks = {}
local changes = {} -- blocks started, made or changed that the plan doesn't have yet (shared.KEY_CHANGES)
local syncing = false
local planMtime = nil
-- The plan as published. It's kept here too because every state.get parses the whole
-- value again, and noctalia stops a call after 25 ms of CPU time.
local published = nil
local checkingProcess = false
local picking = false
local pickerDir = nil -- where the last picked file was
local compose = shared.compose()

local function tr(key, subst)
  return noctalia.tr(key, subst)
end

local function dataDir(): string
  local dir = noctalia.pluginDataDir()
  return dir or noctalia.expandPath("~/.local/state/noctalia/plugins/data/agokule/study-planner")
end

-- Ticks fast during a run, and also right when a block starts or ends, so the
-- timer comes and goes on time, and when the planner is to be told of one that was
-- marked done or started early.
local function tick()
  local now = noctalia.nowMs()
  local interval = (running ~= nil or #pendingExports > 0) and FAST_TICK_MS or SLOW_TICK_MS
  local change = shared.nextChange(published, now)
  if change ~= nil then
    interval = math.clamp(change - now + 50, 250, interval)
  end
  for _, entry in pairs(doneBlocks) do
    if running == nil and #changes == 0 and not entry.told and not entry.failed then
      interval = math.clamp(entry.sendAt - now + 50, 250, interval)
    end
  end
  if #changes > 0 and not changes[1].sent then
    interval = math.clamp(changes[1].sendAt - now + 50, 250, interval)
  end
  noctalia.setUpdateInterval(interval)
end

-- ── calendar export ─────────────────────────────────────────────────────────

-- Writes noctalia's events near today to `path` as JSON. Returns false when
-- noctalia hasn't synced its calendars yet, unless `force`, which writes
-- { synced = false } instead so the planner stops waiting.
local function writeCalendar(path: string, force: boolean): boolean
  local events = noctalia.calendarEvents()
  if events == nil and not force then
    return false
  end
  local now = noctalia.nowMs()
  local out = {}
  for _, e in ipairs(events or {}) do
    if e.endMs >= now - EXPORT_PAST_MS and e.startMs <= now + EXPORT_AHEAD_MS then
      table.insert(out, {
        id = e.id,
        title = e.title,
        calendar = e.calendarName,
        location = e.location,
        start_ms = e.startMs,
        end_ms = e.endMs,
        all_day = e.allDay,
      })
    end
  end
  local text, err = noctalia.json.encode({ synced = events ~= nil, now_ms = now, events = out })
  if text == nil then
    noctalia.log(`study-planner: can't encode the calendar: {err}`)
    return true
  end
  -- Write next to the target and rename, so the planner never reads half a file.
  local tmp = path .. ".part"
  local ok, werr = noctalia.writeFile(tmp, text)
  if ok then
    ok, werr = noctalia.renameFile(tmp, path)
  end
  if not ok then
    noctalia.log(`study-planner: can't write {path}: {werr}`)
  end
  return true
end

local function exportCalendar(path: string)
  if not writeCalendar(path, false) then
    table.insert(pendingExports, { path = path, deadline = noctalia.nowMs() + EXPORT_WAIT_MS })
    tick()
  end
end

local function retryExports()
  local now = noctalia.nowMs()
  local left = {}
  for _, pending in ipairs(pendingExports) do
    if not writeCalendar(pending.path, now >= pending.deadline) then
      table.insert(left, pending)
    end
  end
  pendingExports = left
end

-- ── plan file ───────────────────────────────────────────────────────────────

local function planPath(): string
  return noctalia.expandPath(noctalia.getConfig("plan_file") or "~/.local/state/school-mail-events/study-plan.json")
end

-- What the panel, launcher, timer and mover use of a block.
local BLOCK_FIELDS = { "uid", "task", "title", "time", "date", "day", "class_day", "due", "notes", "task_title",
  "start_ms", "end_ms", "missed", "status", "custom" }

-- The parts of the plan file worth publishing. Most of the file is blocks that are over
-- and the planner's own records, and copying those between scripts takes too long.
-- "Mon Jan 4" for "2027-01-04", as the plan labels its blocks' due dates.
local function dueLabel(due: string): string
  local y, m, d = due:match("^(%d+)-(%d+)-(%d+)$")
  if y == nil then
    return due
  end
  -- Noon stays on the same day whether the host reads the table as UTC or as local time.
  local noon = os.time({ year = tonumber(y), month = tonumber(m), day = tonumber(d), hour = 12 } :: any)
  return os.date("!%a %b ", noon) .. tostring(tonumber(d))
end

local function slimmed(plan)
  local now = noctalia.nowMs()
  local blocks = {}
  for _, block in ipairs(type(plan.blocks) == "table" and plan.blocks or {}) do
    if type(block) == "table" and type(block.end_ms) == "number" and block.end_ms > now then
      local kept = {}
      for _, field in ipairs(BLOCK_FIELDS) do
        kept[field] = block[field]
      end
      table.insert(blocks, kept)
    end
  end
  local tasks = {} -- the ones that aren't finished, by due date
  for id, t in pairs(type(plan.tasks) == "table" and plan.tasks or {}) do
    if type(t) == "table" and not t.done and type(t.title) == "string" then
      table.insert(tasks, { id = id, title = t.title, due = t.due or "", due_label = dueLabel(t.due or "") })
    end
  end
  table.sort(tasks, function(a, b)
    if a.due ~= b.due then
      return b.due == "" or (a.due ~= "" and a.due < b.due)
    end
    return a.title < b.title
  end)
  local ignored = {} -- without the deleted events' .ics text
  for key, x in pairs(type(plan.ignored) == "table" and plan.ignored or {}) do
    if type(x) == "table" then
      ignored[key] = { title = x.title, when = x.when, ["until"] = x["until"], reason = x.reason }
    end
  end
  return {
    blocks = blocks,
    tasks = tasks,
    ignored = ignored,
    updated = plan.updated,
    last_run = plan.last_run,
    overrides = plan.overrides,
    memory = plan.memory,
    warnings = plan.warnings,
  }
end

-- Republishes the plan file if it changed. Returns the published plan when it did.
local function reloadPlan(force: boolean)
  local info = noctalia.fileInfo(planPath())
  local mtime = info and info.mtime or 0
  if not force and mtime == planMtime then
    return nil
  end
  local raw = noctalia.readFile(planPath())
  local plan = raw and noctalia.json.decode(raw)
  if type(plan) ~= "table" then
    planMtime = mtime
    return nil
  end
  published = slimmed(plan)
  noctalia.state.set(shared.KEY_PLAN, published)
  planMtime = mtime -- last, so a call that noctalia stops partway is tried again
  return published
end

-- ── attachments ─────────────────────────────────────────────────────────────

local function attachmentsDir(): string
  return dataDir() .. "/attachments"
end

local function publishCompose(note: string?)
  compose.note = note
  noctalia.state.set(shared.KEY_COMPOSE, compose)
end

-- Replaces the text in the panel's box.
local function setDraft(text: string)
  noctalia.state.set(shared.KEY_DRAFT, text)
  compose.rev += 1
end

local function openPanel()
  noctalia.runAsync({ "noctalia", "msg", "panel-open", shared.PANEL_ID })
end

local function deleteTemp(attachments)
  for _, a in ipairs(attachments or {}) do
    if a.temp then
      noctalia.removeFile(a.path)
    end
  end
end

-- Adds files to the message. `temp` files are pasted images, which are deleted
-- once they've been sent or removed.
local function attach(paths: { string }, temp: boolean)
  local note = nil
  for _, path in ipairs(paths) do
    local name = path:match("([^/]+)/*$") or path
    local info = noctalia.fileInfo(path)
    local known = false
    for _, a in ipairs(compose.attachments) do
      known = known or a.path == path
    end
    if info == nil or info.isDir then
      note = tr("attach.unreadable", { name = name })
    elseif info.size > MAX_FILE_BYTES then
      note = tr("attach.too_big", { name = name, mb = MAX_FILE_BYTES // (1024 * 1024) })
    elseif #compose.attachments >= MAX_ATTACHMENTS and not known then
      note = tr("attach.too_many", { count = MAX_ATTACHMENTS })
    elseif not known then
      local ext = (name:match("%.([^.]+)$") or ""):lower()
      ext = ext == "jpeg" and "jpg" or ext == "tiff" and "tif" or ext
      table.insert(compose.attachments, { path = path, name = name, image = IMAGE_TYPES[ext] ~= nil, temp = temp })
    end
  end
  publishCompose(note)
end

local function detach(path: string)
  for i, a in ipairs(compose.attachments) do
    if a.path == path then
      deleteTemp({ a })
      table.remove(compose.attachments, i)
      break
    end
  end
  publishCompose(nil)
end

local function shellQuote(text: string): string
  return "'" .. text:gsub("'", "'\\''") .. "'"
end

local function pickFiles()
  if picking then
    return
  end
  if not noctalia.commandExists("zenity") then
    publishCompose(tr("attach.missing", { program = "zenity" }))
    return
  end
  local patterns = {}
  for _, ext in ipairs(PICKER_EXTENSIONS) do
    table.insert(patterns, `*.{ext} *.{ext:upper()}`)
  end
  local dir = pickerDir or noctalia.expandPath("~/Downloads")
  local picked = {}
  -- runStream, since runAsync would kill the picker after a minute. The pause lets the compositor
  -- hand focus back to a window first, so that doesn't close the reopened panel.
  picking = noctalia.runStream(
    "zenity --file-selection --multiple --separator='\n'"
      .. ` --title={shellQuote(tr("attach.picker_title"))} --filename={shellQuote(dir .. "/")}`
      .. ` --file-filter={shellQuote(tr("attach.picker_filter") .. " | " .. table.concat(patterns, " "))}`
      .. ` --file-filter={shellQuote(tr("attach.picker_all") .. " | *")}; sleep 0.2; echo @done`,
    function(line)
      if line ~= "@done" then
        if line:sub(1, 1) == "/" then
          table.insert(picked, line)
        end
        return
      end
      picking = false
      if #picked > 0 then
        pickerDir = picked[1]:match("^(.*)/[^/]*$")
      end
      attach(picked, false)
      openPanel()
    end
  )
end

local function pasteImage(ext: string)
  local dir = attachmentsDir()
  noctalia.mkdirAll(dir)
  local path = `{dir}/{tr("attach.pasted")} {noctalia.formatTime("%H.%M.%S")}.{ext}`
  noctalia.runAsync({ "/bin/sh", "-c", 'umask 077; exec wl-paste --type "$1" >"$2"', "sh", IMAGE_TYPES[ext], path },
    function(result)
      local info = noctalia.fileInfo(path)
      if result.exitCode == 0 and info ~= nil and info.size > 0 then
        attach({ path }, true)
      else
        noctalia.removeFile(path)
        publishCompose(tr("attach.paste_failed"))
      end
    end, 20000)
end

local function paste()
  if not noctalia.commandExists("wl-paste") then
    publishCompose(tr("attach.missing", { program = "wl-paste" }))
    return
  end
  noctalia.runAsync({ "wl-paste", "--list-types" }, function(result)
    local types = {}
    for line in result.stdout:gmatch("[^\n]+") do
      types[line] = true
    end
    local function rest()
      for _, ext in ipairs(IMAGE_ORDER) do
        if types[IMAGE_TYPES[ext]] then
          pasteImage(ext)
          return
        end
      end
      publishCompose(tr("attach.nothing"))
    end
    if not types["text/uri-list"] then
      rest()
      return
    end
    -- Files copied in a file manager.
    noctalia.runAsync({ "wl-paste", "--no-newline", "--type", "text/uri-list" }, function(uris)
      local paths = {}
      for line in uris.stdout:gmatch("[^\r\n]+") do
        local path = line:match("^file://[^/]*(/.*)$")
        if path then
          table.insert(paths, (path:gsub("%%(%x%x)", function(hex)
            return string.char(tonumber(hex, 16) :: number)
          end)))
        end
      end
      if #paths > 0 then
        attach(paths, false)
      else
        rest()
      end
    end)
  end)
end

-- ── model and effort ────────────────────────────────────────────────────────

local savedOptions = nil -- options.json as last read or written

local function optionsPath(): string
  return dataDir() .. "/options.json"
end

-- Publishes the saved choice, unless something already has (state outlives a reload).
local function loadOptions()
  savedOptions = noctalia.readFile(optionsPath())
  if noctalia.state.get(shared.KEY_OPTIONS) == nil then
    local options = savedOptions and noctalia.json.decode(savedOptions)
    if type(options) == "table" then
      noctalia.state.set(shared.KEY_OPTIONS, options)
    end
  end
end

local function saveOptions()
  local text = noctalia.json.encode(shared.options())
  if text == nil or text == savedOptions then
    return
  end
  noctalia.mkdirAll(dataDir())
  local ok, err = noctalia.writeFile(optionsPath(), text)
  if ok then
    savedOptions = text
  else
    noctalia.log(`study-planner: can't write {optionsPath()}: {err}`)
  end
end

-- ── timer ───────────────────────────────────────────────────────────────────

local CORNERS = {
  top_left = { "top", "left" },
  top_right = { "top", "right" },
  bottom_left = { "bottom", "left" },
  bottom_right = { "bottom", "right" },
}

local timerShown = nil -- unknown after a reload, so the first sync shows or hides it either way
local moving = nil -- whether the mover is up; unknown after a reload too
local movingFrom = nil -- the connector of the screen the timer was picked up on
-- Where the timer was put down after being moved, from timer-position.json:
-- { corner, output, anchors, margins, clear }. `corner` is the timer_corner setting
-- then, so picking a corner in the settings afterwards puts it back in a corner.
-- `clear` keeps it clear of the bar: the mover's spot buttons set it, while a
-- spot clicked on the screen is measured from the screen's edges. `output` is the
-- connector of the screen it was moved to, or nil when it was only moved around
-- the screen it was on, which leaves the screen to the settings.
local position = nil

local function positionPath(): string
  return dataDir() .. "/timer-position.json"
end

local AXES = { top = "vertical", bottom = "vertical", left = "horizontal", right = "horizontal" }

-- A position as the mover sends it, or nil when it isn't one: up to one of
-- "top"/"bottom" and one of "left"/"right" to anchor to, with a margin for each.
-- Two make a corner, one the middle of that edge, and none the middle of the screen.
local function checkPosition(anchors, margins, clear)
  if type(anchors) ~= "table" or type(margins) ~= "table" then
    return nil
  end
  local out = { anchors = {}, margins = {}, clear = clear == true }
  local seen = {}
  for _, side in ipairs(anchors) do
    local axis = AXES[side]
    local margin = tonumber(margins[side])
    if axis == nil or seen[axis] or margin == nil then
      return nil
    end
    seen[axis] = true
    table.insert(out.anchors, side)
    out.margins[side] = math.max(0, math.floor(margin))
  end
  return out
end

local function loadPosition()
  local raw = noctalia.readFile(positionPath())
  local saved = raw and noctalia.json.decode(raw)
  if type(saved) == "table" then
    position = checkPosition(saved.anchors, saved.margins, saved.clear)
    if position ~= nil then
      position.corner = saved.corner
      position.output = type(saved.output) == "string" and saved.output or nil
    end
  end
end

-- Keeps `new` in timer-position.json, or forgets the position with nil.
local function savePosition(new)
  position = new
  if new == nil then
    noctalia.removeFile(positionPath())
    return
  end
  local text, err = noctalia.json.encode(new)
  if text == nil then
    noctalia.log(`study-planner: can't encode the timer's position: {err}`)
    return
  end
  noctalia.mkdirAll(dataDir())
  local ok, werr = noctalia.writeFile(positionPath(), text)
  if not ok then
    noctalia.log(`study-planner: can't write {positionPath()}: {werr}`)
  end
end

-- The screen the timer goes on, for noctalia.layer.configure: the one it was
-- moved to while that's connected, or else the one the settings pick.
local function timerOutput(): string
  if noctalia.getConfig("timer_output") == "all" then
    return "all"
  end
  for _, output in ipairs(noctalia.outputs()) do
    if position ~= nil and output.name == position.output then
      return output.name
    end
  end
  return "focused"
end

-- Puts the timer where it was moved to, or else in the corner the settings
-- pick, on the screen they pick.
local function placeTimer()
  local corner = noctalia.getConfig("timer_corner") or "bottom_right"
  if position ~= nil and position.corner ~= corner then
    savePosition(nil) -- another corner was picked in the settings since it was moved
  end
  local props = { output = timerOutput() }
  if props.output == "all" and position ~= nil and position.output ~= nil then
    position.output = nil -- every screen was picked in the settings since it was moved to one
    savePosition(position)
  end
  if position ~= nil then
    props.anchors = position.anchors
    props.margins = position.margins
    -- A spot clicked on the screen is measured from its edges, so it may be over the bar.
    props.exclusiveZone = if position.clear then 0 else -1
  else
    props.anchors = CORNERS[corner] or CORNERS.bottom_right
    props.margins = shared.spotMargins(props.anchors)
    props.exclusiveZone = 0 -- clear of the bar
  end
  noctalia.layer.configure(shared.TIMER_ID, props)
end

-- Covers every screen with the mover, to put the timer down somewhere else. When
-- the timer is on all of them, only the one it was picked up on.
local function startMove(output: string)
  if timerShown ~= true then
    return
  end
  moving = true
  movingFrom = output
  local over = "all"
  if noctalia.getConfig("timer_output") == "all" then
    over = output ~= "" and output or "focused"
  end
  noctalia.layer.configure(shared.MOVER_ID, { output = over })
  noctalia.layer.show(shared.MOVER_ID)
end

local function endMove()
  if moving ~= false then
    moving = false
    noctalia.layer.hide(shared.MOVER_ID)
  end
end

-- Shows the timer while a block is going on, unless it's turned off or the
-- panel is open (which shows the same block, and would be underneath it).
local function syncTimer()
  local want = noctalia.getConfig("timer") ~= false
    and noctalia.state.get(shared.KEY_PANEL_OPEN) ~= true
    and shared.currentBlock(published, noctalia.nowMs()) ~= nil
  if want == timerShown then
    return
  end
  timerShown = want
  if want then
    placeTimer()
    noctalia.layer.show(shared.TIMER_ID)
  else
    noctalia.layer.hide(shared.TIMER_ID)
    endMove()
  end
end

-- ── done blocks ─────────────────────────────────────────────────────────────

local function donePath(): string
  return dataDir() .. "/done-blocks.json"
end

-- Publishes the done blocks and keeps them in done-blocks.json, without those
-- that are over and that the planner knows about.
local function saveDone()
  local now = noctalia.nowMs()
  local uids, kept = {}, {}
  for uid, entry in pairs(doneBlocks) do
    if not entry.told or entry.endMs > now then
      kept[uid] = entry
      uids[uid] = true
    end
  end
  doneBlocks = kept
  noctalia.state.set(shared.KEY_DONE, uids)
  if next(kept) == nil then
    noctalia.removeFile(donePath())
    return
  end
  local text, err = noctalia.json.encode(kept)
  if text == nil then
    noctalia.log(`study-planner: can't encode the done blocks: {err}`)
    return
  end
  noctalia.mkdirAll(dataDir())
  local ok, werr = noctalia.writeFile(donePath(), text)
  if not ok then
    noctalia.log(`study-planner: can't write {donePath()}: {werr}`)
  end
end

local function loadDone()
  local raw = noctalia.readFile(donePath())
  local saved = raw and noctalia.json.decode(raw)
  for uid, entry in pairs(type(saved) == "table" and saved or {}) do
    if type(entry) == "table" and type(entry.endMs) == "number" and type(entry.sendAt) == "number" then
      doneBlocks[uid] = entry
    end
  end
  saveDone()
end

-- Marks a block that's going on as done, with a notification to undo it.
local function markDone(uid: string)
  local now = noctalia.nowMs()
  local block = shared.currentBlock(published, now)
  if block == nil or block.uid ~= uid then
    return -- over, or marked already
  end
  doneBlocks[uid] = {
    title = block.title,
    date = block.date,
    time = block.time,
    finished = noctalia.formatTime("%H:%M", now // 1000),
    endMs = block.end_ms,
    -- The planner works in whole minutes, and a block only counts as started from the minute after.
    sendAt = math.max(now + UNDO_MS, block.start_ms + 61000),
    told = false,
    failed = false,
  }
  saveDone()
  syncTimer()
  tick()
  noctalia.notify(tr("done.marked"), tr("done.marked_body", { title = block.title }), {
    actions = { { id = "undo", label = tr("done.undo") } },
    onAction = "onDoneAction",
    context = uid,
  })
end

-- Brings a block marked done back, unless the planner has been told.
local function undoDone(uid: string)
  local entry = doneBlocks[uid]
  if entry == nil then
    return
  end
  if entry.told or (running ~= nil and table.find(running.reports, uid)) then
    noctalia.notifyError(tr("done.too_late"), tr("done.too_late_body"))
    return
  end
  doneBlocks[uid] = nil
  saveDone()
  syncTimer()
  tick()
end

-- The done blocks the planner hasn't been told about: their uids, and what to say.
local function untoldBlocks(): ({ string }, { string })
  local uids, lines = {}, {}
  for uid, entry in pairs(doneBlocks) do
    if not entry.told then
      table.insert(uids, uid)
    end
  end
  table.sort(uids, function(a, b)
    return doneBlocks[a].endMs < doneBlocks[b].endMs
  end)
  for _, uid in ipairs(uids) do
    table.insert(lines, tr("done.report", doneBlocks[uid]))
  end
  return uids, lines
end

-- ── starting, making and changing blocks ────────────────────────────────────

local function publishChanges()
  noctalia.state.set(shared.KEY_CHANGES, changes)
  syncTimer()
  tick()
end

-- Takes a change back that the script hasn't been told about, and with a block of the
-- student's own, what was changed about it since.
local function dropChange(change)
  local left = {}
  for _, c in ipairs(changes) do
    if c ~= change and (c.sent or change.kind ~= "new" or c.block.uid ~= change.block.uid) then
      table.insert(left, c)
    end
  end
  changes = left
end

-- Shows a block as it was just started, made or changed, and has the script told in ten
-- seconds, with a notification to undo it until then.
local function addChange(kind: string, block, now: number)
  -- Starting something else that soon means they changed their mind about the last one, and
  -- so does changing the same block again.
  for _, c in ipairs(table.clone(changes)) do
    if not c.sent and (kind == "edit") == (c.kind == "edit") and (kind ~= "edit" or c.block.uid == block.uid) then
      dropChange(c)
    end
  end
  local before = shared.upcomingBlocks(published)
  local id = `c{math.floor(now)}`
  table.insert(changes, { id = id, kind = kind, block = block, now = now - now % 60000, sendAt = now + UNDO_MS, sent = false })
  publishChanges()

  -- What it gets in the way of: blocks that aren't where they were anymore.
  local after = {}
  for _, b in ipairs(shared.upcomingBlocks(published)) do
    after[b.uid] = b.time
  end
  local waiting = {}
  local stopped = nil
  for _, b in ipairs(before) do
    if b.uid ~= block.uid and after[b.uid] ~= b.time then
      if b.start_ms <= now then
        stopped = b
      else
        table.insert(waiting, `“{b.title}”`)
      end
    end
  end
  local body = if kind == "edit" then tr("edit.changed_body", { title = block.title, time = block.time })
    else tr("start.started_body", { title = block.title, ["until"] = noctalia.formatTime("%H:%M", block.end_ms // 1000) })
  if stopped ~= nil then
    body ..= "\n" .. tr(stopped.custom and "start.stopped_own" or "start.stopped", { title = stopped.title })
  end
  if #waiting > 0 then
    body ..= "\n" .. tr(kind == "edit" and "edit.waiting" or "start.waiting", { titles = table.concat(waiting, ", ") })
  end
  local titles = { start = "start.started", new = "new.started", edit = "edit.changed" }
  noctalia.notify(tr(titles[kind]), body, {
    actions = { { id = "undo", label = tr("done.undo") } },
    onAction = "onChangeAction",
    context = id,
  })
end

local function upcomingBlock(uid: string)
  for _, b in ipairs(shared.upcomingBlocks(published)) do
    if b.uid == uid then
      return b
    end
  end
  return nil
end

-- Starts a block before its time, for its whole length.
local function startBlock(uid: string)
  local now = noctalia.nowMs()
  local block = upcomingBlock(uid)
  if block == nil or block.start_ms <= now then
    return -- it has started, or the plan changed
  end
  local start = now - now % 60000 -- the plan is in whole minutes
  addChange("start", shared.placed(block, start, start + block.end_ms - block.start_ms), now)
end

-- Starts a block of the student's own.
local function newBlock(task: string, title: string, notes: string, minutes: number)
  local now = noctalia.nowMs()
  local start = now - now % 60000
  local found = nil
  for _, t in ipairs(published and published.tasks or {}) do
    if t.id == task then
      found = t
    end
  end
  title = noctalia.string.trim(title)
  if title == "" and found ~= nil then
    title = found.title
  end
  if title == "" then
    noctalia.notifyError(tr("new.failed"), tr("new.no_name"))
    return
  end
  local block = {
    uid = string.format("school-study-%016x", math.floor(now)),
    task = found and task or "",
    task_title = found and found.title or "",
    due = found and found.due_label or "",
    title = title,
    notes = noctalia.string.trim(notes),
    custom = true,
  }
  addChange("new", shared.placed(block, start, start + math.clamp(math.floor(minutes), 5, 720) * 60000), now)
end

-- Changes when a block starts and ends.
local function editBlock(uid: string, startMs: number, endMs: number)
  local block = upcomingBlock(uid)
  if block == nil then
    noctalia.notifyError(tr("edit.failed"), tr("edit.gone"))
  elseif block.start_ms ~= startMs or block.end_ms ~= endMs then
    addChange("edit", shared.placed(block, startMs, endMs), noctalia.nowMs())
  end
end

-- Has the script make the oldest change in the plan, once it can't be undone anymore. It
-- waits for a run that's going on, for up to five minutes.
local function sendChanges()
  local this = changes[1]
  if this == nil or this.sent or noctalia.nowMs() < this.sendAt then
    return
  end
  local function clock(ms: number): string
    return noctalia.formatTime("%Y-%m-%dT%H:%M", ms // 1000)
  end
  local block = this.block
  local request = { uid = block.uid, start = clock(block.start_ms), ["end"] = clock(block.end_ms), done = {} }
  if this.kind ~= "edit" then
    request.task = block.task
  end
  if this.kind == "new" then
    request.task_title = block.task_title
    request.title = block.title
    request.notes = block.notes
  end
  for uid in pairs(doneBlocks) do
    table.insert(request.done, uid)
  end
  local json = noctalia.json.encode(request) or "{}"
  local option = `--{this.kind}-block`
  local failed = tr(`{this.kind}.failed`)
  local script = noctalia.expandPath(noctalia.getConfig("script") or "~/.config/scripts/school_mail_events.py")
  local last = ""
  this.sent = true
  publishChanges()
  local function finished()
    for i, c in ipairs(changes) do
      if c.id == this.id then
        table.remove(changes, i)
        break
      end
    end
    publishChanges()
  end
  -- runStream, since runAsync would kill it after a minute.
  local ok = noctalia.runStream(
    `{shellQuote(script)} {option} {shellQuote(json)} 2>&1; echo "@exit $?"`,
    function(line)
      local code = line:match("^@exit (%d+)$")
      if code == nil then
        last = line
        return
      end
      reloadPlan(true)
      finished()
      if code ~= "0" then
        noctalia.log(`study-planner: {option} failed: {last}`)
        noctalia.notifyError(failed, (last:gsub("^school%-mail%-events: ", "")))
      end
    end)
  if not ok then
    finished()
    noctalia.notifyError(failed, tr("status.no_start"))
  end
end

-- Takes a change back, unless the script has been told.
local function undoChange(id: string)
  for _, c in ipairs(changes) do
    if c.id == id and not c.sent then
      dropChange(c)
      publishChanges()
      return
    end
  end
  noctalia.notifyError(tr("done.too_late"), tr("start.too_late_body"))
end

-- ── syncing ─────────────────────────────────────────────────────────────────

local function finishSync(ok: boolean, message: string)
  syncing = false
  noctalia.state.set(shared.KEY_SYNC, { running = false, ok = ok, message = message, finishedMs = noctalia.nowMs() })
  -- With the panel open, the result is already on screen.
  if noctalia.state.get(shared.KEY_PANEL_OPEN) ~= true then
    if ok then
      noctalia.notify(tr("sync.done"), message)
    else
      noctalia.notifyError(tr("sync.failed"), message)
    end
  end
end

-- Has the script sync with iCloud, which is where plans changed in the Claude app or
-- on another computer come from. The activity check does it too, every 15 minutes.
local function syncNow()
  if syncing then
    return
  end
  local script = noctalia.expandPath(noctalia.getConfig("script") or "~/.config/scripts/school_mail_events.py")
  local before = noctalia.fileInfo(planPath())
  local last = ""
  syncing = true
  noctalia.state.set(shared.KEY_SYNC, { running = true })
  -- runStream, since the script waits for a planner run that's going on, and runAsync
  -- would kill it after a minute.
  local ok = noctalia.runStream(`{shellQuote(script)} --sync 2>&1; echo "@exit $?"`, function(line)
    local code = line:match("^@exit (%d+)$")
    if code == nil then
      last = line
      return
    end
    if code ~= "0" then
      noctalia.log(`study-planner: --sync failed: {last}`)
      finishSync(false, (last:gsub("^school%-mail%-events: ", "")))
      return
    end
    local after = noctalia.fileInfo(planPath())
    local changed = (before and before.mtime) ~= (after and after.mtime)
    -- Before the plan is read, so the sync still ends if noctalia stops this call for taking too
    -- long. update() reads the plan then.
    finishSync(true, tr(changed and "sync.changed" or "sync.same"))
    if reloadPlan(false) ~= nil then
      syncTimer()
      tick()
    end
  end)
  if not ok then
    finishSync(false, tr("status.no_start"))
  end
end

-- ── runs ────────────────────────────────────────────────────────────────────

local function finish(ok: boolean, message: string)
  local run = running
  if run == nil then
    return
  end
  running = nil
  for _, uid in ipairs(run.reports) do
    local entry = doneBlocks[uid]
    if entry ~= nil then
      entry.told = ok
      entry.failed = not ok
    end
  end
  if #run.reports > 0 then
    saveDone()
    if not ok then
      message ..= "\n" .. tr("done.untold")
    end
  end
  tick()
  noctalia.removeFile(run.calendarPath) -- normally the planner already has
  if ok then
    deleteTemp(run.attachments)
  elseif run.compose then
    -- Put the message back so it can be sent again.
    if (noctalia.state.get(shared.KEY_DRAFT) or "") == "" then
      setDraft(run.text)
    end
    for _, a in ipairs(run.attachments) do
      table.insert(compose.attachments, a)
    end
    publishCompose(nil)
  end
  noctalia.state.set(shared.KEY_STATUS, {
    running = false,
    requestId = run.requestId,
    ok = ok,
    message = message,
    finishedMs = noctalia.nowMs(),
  })
  -- With the panel open, the result is already on screen.
  if run.notify or noctalia.state.get(shared.KEY_PANEL_OPEN) ~= true then
    local options = { actions = { { id = "open", label = tr("notify.open") } }, onAction = "onNotifyAction" }
    if ok then
      noctalia.notify(tr("notify.done"), message, options)
    else
      noctalia.notifyError(tr("notify.failed"), message, options)
    end
  end
end

-- The end of the planner's log, for when it died without saying why.
local function logTail(): string
  local raw = noctalia.readFile(dataDir() .. "/last-run.log") or ""
  local lines = {}
  for line in raw:gmatch("[^\n]+") do
    table.insert(lines, line)
  end
  return table.concat(lines, "\n", math.max(1, #lines - 4))
end

-- `fromCompose` sends the panel's message, with its attachments. Blocks marked
-- done that the planner doesn't know about go in front of the message. Returns
-- whether the planner started.
local function startRun(text: string, notify: boolean, requestId: string, fromCompose: boolean): boolean
  if running ~= nil then
    noctalia.notifyError(tr("notify.failed"), tr("status.busy"))
    return false
  end
  local dir = dataDir()
  noctalia.mkdirAll(dir)
  local calendarPath = `{dir}/calendar-{requestId}.json`
  if not writeCalendar(calendarPath, false) then
    noctalia.notifyError(tr("notify.failed"), tr("status.not_synced"))
    return false
  end
  local script = noctalia.expandPath(noctalia.getConfig("script") or "~/.config/scripts/school_mail_events.py")
  -- sh only redirects the output to the log; every value is a separate argument.
  local argv = { "/bin/sh", "-c", 'exec "$@" >"$0" 2>&1', `{dir}/last-run.log`, script, "--plan",
    "--calendar", calendarPath, "--request-id", requestId }
  local reports, lines = untoldBlocks()
  if text ~= "" then
    table.insert(lines, text)
  end
  local request = table.concat(lines, "\n\n")
  if request ~= "" then
    table.insert(argv, "--request")
    table.insert(argv, request)
  end
  local attachments = fromCompose and compose.attachments or {}
  for _, a in ipairs(attachments) do
    table.insert(argv, "--attach")
    table.insert(argv, a.path)
  end
  local options = shared.options()
  if options.model ~= "" then
    table.insert(argv, "--plan-model")
    table.insert(argv, options.model)
  end
  if options.effort ~= "" then
    table.insert(argv, "--plan-effort")
    table.insert(argv, options.effort)
  end
  if not noctalia.runAsync(argv) then
    noctalia.removeFile(calendarPath)
    noctalia.notifyError(tr("notify.failed"), tr("status.no_start"))
    return false
  end
  running = {
    requestId = requestId,
    text = text,
    reports = reports,
    notify = notify,
    startedMs = noctalia.nowMs(),
    calendarPath = calendarPath,
    gone = 0,
    compose = fromCompose,
    attachments = attachments,
  }
  noctalia.state.set(shared.KEY_STATUS, {
    running = true,
    requestId = requestId,
    text = text,
    request = request,
    reports = reports,
    startedMs = running.startedMs,
    compose = fromCompose,
    attachments = attachments,
    model = options.model,
    effort = options.effort,
  })
  if fromCompose then
    compose.attachments = {}
    setDraft("")
    publishCompose(nil)
  end
  tick()
  return true
end

-- Tells the planner about blocks marked done, once they can't be undone anymore
-- and it isn't busy. Ones just started or changed have to be in the plan first.
local function sendReports()
  if running ~= nil or #changes > 0 then
    return
  end
  local now = noctalia.nowMs()
  local due = false
  for _, entry in pairs(doneBlocks) do
    due = due or (not entry.told and not entry.failed and entry.sendAt <= now)
  end
  if due and not startRun("", true, `r{math.floor(now)}`, false) then
    for _, entry in pairs(doneBlocks) do
      entry.failed = not entry.told
    end
    saveDone()
  end
end

-- Finishes the run once the plan file carries its result, or once its process
-- is gone without one.
local function checkRun(plan)
  local run = running
  if run == nil then
    return
  end
  plan = plan or published
  local last = type(plan) == "table" and plan.last_run or nil
  if type(last) == "table" and last.id == run.requestId then
    if last.ok then
      finish(true, last.summary or "")
    else
      finish(false, last.error or tr("status.unknown_error"))
    end
    return
  end
  if noctalia.nowMs() - run.startedMs > RUN_TIMEOUT_MS then
    finish(false, tr("status.timeout"))
    return
  end
  if checkingProcess then
    return
  end
  checkingProcess = true
  noctalia.processMatches(function(matched)
    checkingProcess = false
    if running == nil or running.requestId ~= run.requestId then
      return
    end
    -- Two misses in a row, so a result written just before the process exits wins.
    run.gone = matched and 0 or run.gone + 1
    if run.gone >= 2 then
      local tail = logTail()
      finish(false, tail ~= "" and tail or tr("status.unknown_error"))
    end
  end, "--request-id", run.requestId)
end

-- ── callbacks ───────────────────────────────────────────────────────────────

noctalia.state.watch(shared.KEY_COMMAND, function(command)
  if type(command) ~= "table" then
    return
  end
  if command.action == "replan" then
    local text = type(command.text) == "string" and noctalia.string.trim(command.text) or ""
    startRun(text, command.notify == true, tostring(command.requestId or `r{math.floor(noctalia.nowMs())}`),
      command.compose == true)
  elseif command.action == "clear-note" then
    publishCompose(nil)
  elseif command.action == "done" then
    markDone(tostring(command.uid))
  elseif command.action == "start" then
    startBlock(tostring(command.uid))
  elseif command.action == "new" then
    newBlock(tostring(command.task or ""), tostring(command.title or ""), tostring(command.notes or ""),
      tonumber(command.minutes) or 45)
  elseif command.action == "edit" then
    editBlock(tostring(command.uid), command.startMs, command.endMs)
  elseif command.action == "sync" then
    syncNow()
  elseif command.action == "timer-move" then
    startMove(tostring(command.output or ""))
  elseif command.action == "timer-place" then
    local new = checkPosition(command.anchors, command.margins, command.clear)
    if new ~= nil then
      new.corner = noctalia.getConfig("timer_corner") or "bottom_right"
      local output = tostring(command.output or "")
      if output ~= "" and output ~= movingFrom then
        new.output = output
      elseif position ~= nil then
        new.output = position.output -- still on the screen it was moved to before, if any
      end
      savePosition(new)
      placeTimer()
    end
    endMove()
  elseif command.action == "timer-cancel" then
    endMove()
  elseif command.action == "timer-reset" then
    savePosition(nil)
    placeTimer()
    endMove()
  elseif running ~= nil then
    return -- the panel's box is off during a run
  elseif command.action == "pick" then
    pickFiles()
  elseif command.action == "paste" then
    paste()
  elseif command.action == "detach" then
    detach(tostring(command.path))
  end
end)

noctalia.state.watch(shared.KEY_OPTIONS, function()
  saveOptions()
end)

noctalia.state.watch(shared.KEY_PANEL_OPEN, function()
  syncTimer()
end)

function onIpc(event, payload)
  if event == "export-calendar" then
    if payload == nil or payload == "" then
      noctalia.log("study-planner: export-calendar needs a path")
      return
    end
    exportCalendar(noctalia.expandPath(payload))
  elseif event == "replan" then
    startRun(noctalia.string.trim(payload or ""), true, `r{math.floor(noctalia.nowMs())}`, false)
  elseif event == "reload" then
    reloadPlan(true)
  elseif event == "done" then
    local block = shared.currentBlock(published, noctalia.nowMs())
    if block ~= nil then
      markDone(block.uid)
    end
  elseif event == "start" then
    local uid = noctalia.string.trim(payload or "")
    for _, block in ipairs(shared.upcomingBlocks(published)) do
      if uid == "" and block.start_ms > noctalia.nowMs() then
        uid = block.uid
      end
    end
    startBlock(uid)
  elseif event == "new" or event == "edit" then
    local given = noctalia.json.decode(payload or "")
    if type(given) ~= "table" then
      noctalia.log(`study-planner: {event} needs JSON, got {payload}`)
    elseif event == "new" then
      newBlock(tostring(given.task or ""), tostring(given.title or ""), tostring(given.notes or ""),
        tonumber(given.minutes) or 45)
    else
      local uid = tostring(given.uid or "")
      local block = if uid ~= "" then upcomingBlock(uid) else shared.upcomingBlocks(published)[1]
      if block == nil then
        noctalia.notifyError(tr("edit.failed"), tr("edit.gone"))
        return
      end
      local startMs, endMs = shared.typedTimes(block, tostring(given.start or ""), tostring(given["end"] or ""),
        noctalia.nowMs())
      if startMs == nil then
        noctalia.notifyError(tr("edit.failed"), tr(`edit.{endMs}`))
      else
        editBlock(block.uid, startMs, endMs)
      end
    end
  elseif event == "sync" then
    syncNow()
  elseif event == "timer-reset" then
    savePosition(nil)
    placeTimer()
  elseif event == "options" then
    local model, effort = (payload or ""):match("^%s*(%S+)%s+(%S+)%s*$")
    model = model == "default" and "" or model
    effort = effort == "default" and "" or effort
    if table.find(shared.MODELS, model) and table.find(shared.EFFORTS, effort) then
      shared.setOptions(model, effort)
    else
      noctalia.log(`study-planner: options needs "<model> <effort>", got {payload}`)
    end
  end
end

function onNotifyAction(id, context)
  if id == "open" or id == "default" then
    if noctalia.state.get(shared.KEY_PANEL_OPEN) ~= true then
      noctalia.togglePanel(shared.PANEL_ID)
    end
  end
end

function onDoneAction(id, uid)
  if id == "undo" then
    undoDone(tostring(uid))
  end
end

function onChangeAction(id, change)
  if id == "undo" then
    undoChange(tostring(change))
  end
end

function onConfigChanged()
  reloadPlan(true)
  timerShown = nil -- shows it again, in the corner and on the screen the settings now say
  syncTimer()
  tick()
end

-- The screen the timer was moved to may have been unplugged, or be back.
function onOutputsChanged()
  if timerShown == true then
    placeTimer()
  end
end

function update()
  if #pendingExports > 0 then
    retryExports()
  end
  local plan = reloadPlan(false)
  checkRun(plan)
  sendChanges()
  sendReports()
  syncTimer()
  tick()
end

-- State outlives a reload of this script, so pick a run that was going back up.
local status = noctalia.state.get(shared.KEY_STATUS)
if type(status) == "table" and status.running and status.requestId then
  running = {
    requestId = status.requestId,
    text = status.text or "",
    reports = status.reports or {},
    notify = true,
    startedMs = status.startedMs or noctalia.nowMs(),
    calendarPath = `{dataDir()}/calendar-{status.requestId}.json`,
    gone = 0,
    compose = status.compose == true,
    attachments = status.attachments or {},
  }
elseif status == nil then
  noctalia.state.set(shared.KEY_STATUS, { running = false })
end
-- Pasted images from before noctalia restarted belong to no message anymore.
if noctalia.state.get(shared.KEY_COMPOSE) == nil then
  for _, name in ipairs(noctalia.listDir(attachmentsDir()) or {}) do
    noctalia.removeFile(`{attachmentsDir()}/{name}`)
  end
  publishCompose(nil)
end
loadOptions()
loadPosition()
loadDone()
-- Changes from before this script reloaded. The planner script may not have heard of the
-- first one, and telling it twice does no harm.
changes = noctalia.state.get(shared.KEY_CHANGES) or {}
for _, change in ipairs(changes) do
  change.sent = false
end
-- A sync that was going on when this script reloaded can't report back anymore.
noctalia.state.set(shared.KEY_SYNC, nil)
if reloadPlan(true) == nil then
  published = noctalia.state.get(shared.KEY_PLAN) -- from before this script reloaded
end
syncTimer()
tick()
