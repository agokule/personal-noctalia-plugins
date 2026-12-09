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
--   plan     the decoded plan file, republished whenever the file changes
--   status   { running = true, requestId, text, startedMs } while a run is
--            going, then { running = false, requestId, ok, message, finishedMs }
--   command  set by the panel and launcher: { action = "replan", text, notify, requestId }
--
-- IPC, for scripts and testing:
--   noctalia msg plugin agokule/study-planner:service all export-calendar <path>
--   noctalia msg plugin agokule/study-planner:service all replan [text]

local shared = require("./shared.luau")

local DAY_MS = 86400000
local EXPORT_PAST_MS = 8 * DAY_MS -- the planner looks back a week
local EXPORT_AHEAD_MS = 35 * DAY_MS -- and four weeks ahead, for deadlines
local EXPORT_WAIT_MS = 90000 -- how long to wait for noctalia's first calendar sync
local RUN_TIMEOUT_MS = 20 * 60000 -- the planner can wait 5 minutes for the email check's lock
local FAST_TICK_MS = 2000
local SLOW_TICK_MS = 15000

local pendingExports = {} -- { path, deadline }
local running = nil -- { requestId, text, notify, startedMs, calendarPath, gone }
local planMtime = nil
local checkingProcess = false

local function tr(key, subst)
  return noctalia.tr(key, subst)
end

local function dataDir(): string
  local dir = noctalia.pluginDataDir()
  return dir or noctalia.expandPath("~/.local/state/noctalia/plugins/data/agokule/study-planner")
end

local function tick()
  noctalia.setUpdateInterval((running ~= nil or #pendingExports > 0) and FAST_TICK_MS or SLOW_TICK_MS)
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

-- Republishes the plan file if it changed. Returns the decoded plan when it did.
local function reloadPlan(force: boolean)
  local info = noctalia.fileInfo(planPath())
  local mtime = info and info.mtime or 0
  if not force and mtime == planMtime then
    return nil
  end
  planMtime = mtime
  local raw = noctalia.readFile(planPath())
  local plan = raw and noctalia.json.decode(raw)
  if type(plan) ~= "table" then
    return nil
  end
  noctalia.state.set(shared.KEY_PLAN, plan)
  return plan
end

-- ── runs ────────────────────────────────────────────────────────────────────

local function finish(ok: boolean, message: string)
  local run = running
  if run == nil then
    return
  end
  running = nil
  tick()
  noctalia.removeFile(run.calendarPath) -- normally the planner already has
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

local function startRun(text: string, notify: boolean, requestId: string)
  if running ~= nil then
    noctalia.notifyError(tr("notify.failed"), tr("status.busy"))
    return
  end
  local dir = dataDir()
  noctalia.mkdirAll(dir)
  local calendarPath = `{dir}/calendar-{requestId}.json`
  if not writeCalendar(calendarPath, false) then
    noctalia.notifyError(tr("notify.failed"), tr("status.not_synced"))
    return
  end
  local script = noctalia.expandPath(noctalia.getConfig("script") or "~/.config/scripts/school_mail_events.py")
  -- sh only redirects the output to the log; every value is a separate argument.
  local argv = { "/bin/sh", "-c", 'exec "$@" >"$0" 2>&1', `{dir}/last-run.log`, script, "--plan",
    "--calendar", calendarPath, "--request-id", requestId }
  if text ~= "" then
    table.insert(argv, "--request")
    table.insert(argv, text)
  end
  if not noctalia.runAsync(argv) then
    noctalia.removeFile(calendarPath)
    noctalia.notifyError(tr("notify.failed"), tr("status.no_start"))
    return
  end
  running = {
    requestId = requestId,
    text = text,
    notify = notify,
    startedMs = noctalia.nowMs(),
    calendarPath = calendarPath,
    gone = 0,
  }
  noctalia.state.set(shared.KEY_STATUS, {
    running = true,
    requestId = requestId,
    text = text,
    startedMs = running.startedMs,
  })
  tick()
end

-- Finishes the run once the plan file carries its result, or once its process
-- is gone without one.
local function checkRun(plan)
  local run = running
  if run == nil then
    return
  end
  plan = plan or noctalia.state.get(shared.KEY_PLAN)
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
  if type(command) ~= "table" or command.action ~= "replan" then
    return
  end
  local text = type(command.text) == "string" and noctalia.string.trim(command.text) or ""
  startRun(text, command.notify == true, tostring(command.requestId or `r{math.floor(noctalia.nowMs())}`))
end)

function onIpc(event, payload)
  if event == "export-calendar" then
    if payload == nil or payload == "" then
      noctalia.log("study-planner: export-calendar needs a path")
      return
    end
    exportCalendar(noctalia.expandPath(payload))
  elseif event == "replan" then
    startRun(noctalia.string.trim(payload or ""), true, `r{math.floor(noctalia.nowMs())}`)
  elseif event == "reload" then
    reloadPlan(true)
  end
end

function onNotifyAction(id, context)
  if id == "open" or id == "default" then
    if noctalia.state.get(shared.KEY_PANEL_OPEN) ~= true then
      noctalia.togglePanel(shared.PANEL_ID)
    end
  end
end

function onConfigChanged()
  reloadPlan(true)
end

function update()
  if #pendingExports > 0 then
    retryExports()
    tick()
  end
  local plan = reloadPlan(false)
  checkRun(plan)
end

-- State outlives a reload of this script, so pick a run that was going back up.
local status = noctalia.state.get(shared.KEY_STATUS)
if type(status) == "table" and status.running and status.requestId then
  running = {
    requestId = status.requestId,
    text = status.text or "",
    notify = true,
    startedMs = status.startedMs or noctalia.nowMs(),
    calendarPath = `{dataDir()}/calendar-{status.requestId}.json`,
    gone = 0,
  }
elseif status == nil then
  noctalia.state.set(shared.KEY_STATUS, { running = false })
end
reloadPlan(true)
tick()
