--!nonstrict
-- Names and helpers shared by the service, panel, launcher, timer and mover.

local M = {}

M.PANEL_ID = "agokule/study-planner:panel"
M.TIMER_ID = "timer" -- the [[layer]] shown during a block, by its local id
M.MOVER_ID = "mover" -- the [[layer]] over the screens while the timer is moved

-- noctalia.state keys. The service owns "plan" and "status"; the panel and
-- launcher send work to it through "command", and so do the timer and mover.
M.KEY_PLAN = "plan"
M.KEY_STATUS = "status"
M.KEY_COMMAND = "command"
M.KEY_PANEL_OPEN = "panel_open"
-- The message being written. A panel is destroyed when it loses focus, so it
-- lives here instead: the text in "draft", which the panel updates as you type,
-- and its attachments in "compose", which the service owns.
--   compose = { rev, attachments = { { path, name, image, temp } }, note }
-- `rev` changes when the service replaces the draft, so the panel makes a new
-- input (an input only takes its text when it's created). `note` says why
-- something couldn't be attached.
M.KEY_DRAFT = "draft"
M.KEY_COMPOSE = "compose"
-- Which Claude model and effort the planner uses: { model, effort }, each one
-- of the values below, with "" for the script's or the model's default. The
-- panel sets it and the service keeps it in options.json. Only runs the plugin
-- starts use it, not the daily email check.
M.KEY_OPTIONS = "options"
-- The uid of the block whose timer was shrunk to just the time left. The next
-- block opens full size again.
M.KEY_TIMER_SMALL = "timer_small"
-- The blocks marked done on the timer before they were over: { [uid] = true }.
-- The service owns it.
M.KEY_DONE = "done_blocks"
-- The block that was just started early, until the plan has it at its new time:
-- { block, start, sendAt, sent }, `block` being the block as moved. It shows at
-- once this way, while the script takes a few seconds, or longer when it has to
-- wait for a run. The service owns it.
M.KEY_STARTED = "started"
-- The connector of the screen the pointer is on while the timer is moved. There's
-- a mover on each screen, and only that one shows the copy of the timer.
M.KEY_MOVER_OUTPUT = "mover_output"
-- The last sync with iCloud asked for here: { running, ok, message, finishedMs }. The
-- service owns it.
M.KEY_SYNC = "sync"

M.MODELS = { "", "fable", "opus", "sonnet", "haiku" } -- claude --model aliases
M.EFFORTS = { "", "low", "medium", "high", "xhigh", "max" } -- claude --effort levels

local function command(fields)
  fields.requestId = `r{math.floor(noctalia.nowMs())}`
  noctalia.state.set(M.KEY_COMMAND, fields)
end

-- Asks the service to replan. `text` is what to tell the planner ("" for a
-- plain replan). With `notify`, the result is also shown as a notification.
function M.replan(text: string, notify: boolean)
  command({ action = "replan", text = text, notify = notify })
end

-- Sends the message being written, with its attachments.
function M.send(text: string)
  command({ action = "replan", text = text, notify = false, compose = true })
end

-- Opens the file picker. The panel closes meanwhile and comes back after.
function M.pickFiles()
  command({ action = "pick" })
end

-- Attaches the image or files in the clipboard. Ctrl+V can't do this: noctalia
-- only pastes text with it, and catching it with capture_keys isn't reliable
-- (5.8.0 misses presses after Ctrl is released before V, and text wouldn't be
-- pasted anymore).
function M.paste()
  command({ action = "paste" })
end

function M.detach(path: string)
  command({ action = "detach", path = path })
end

function M.clearNote()
  command({ action = "clear-note" })
end

-- Gets the newest plan from iCloud, without replanning.
function M.sync()
  command({ action = "sync" })
end

-- Marks a block that's still going on as done. The service hides the timer and
-- tells the planner.
function M.finishBlock(uid: string)
  command({ action = "done", uid = uid })
end

-- Starts a block before its time, for its whole length.
function M.startBlock(uid: string)
  command({ action = "start", uid = uid })
end

-- Picks the timer up from `output` (its screen's connector), to put it down
-- somewhere else.
function M.moveTimer(output: string)
  command({ action = "timer-move", output = output })
end

-- Puts the timer down on `output`: `anchors` are the edges it's measured from (up to one of
-- "top" or "bottom" and one of "left" or "right": two make a corner, one the
-- middle of an edge, none the middle of the screen), and `margins` its distance
-- from them. Measured from the screen's edges, bar included, unless `clear`,
-- which keeps it clear of the bar.
function M.placeTimer(output: string, anchors: { string }, margins: { [string]: number }, clear: boolean)
  command({ action = "timer-place", output = output, anchors = anchors, margins = margins, clear = clear })
end

M.SPOT_MARGIN = 16 -- how far the timer stays from the edges it's put against

-- The margins that put the timer against `anchors`, clear of the bar.
function M.spotMargins(anchors: { string }): { [string]: number }
  local margins = {}
  for _, side in ipairs(anchors) do
    margins[side] = M.SPOT_MARGIN
  end
  return margins
end

-- Puts the timer back down where it was.
function M.cancelMove()
  command({ action = "timer-cancel" })
end

-- Puts the timer back in the corner the settings pick.
function M.resetTimer()
  command({ action = "timer-reset" })
end

function M.compose()
  local compose = noctalia.state.get(M.KEY_COMPOSE)
  return type(compose) == "table" and compose or { rev = 0, attachments = {} }
end

-- The model and effort to plan with, with anything unknown read as the default.
function M.options(): { model: string, effort: string }
  local options = noctalia.state.get(M.KEY_OPTIONS)
  options = type(options) == "table" and options or {}
  return {
    model = table.find(M.MODELS, options.model) and options.model or "",
    effort = table.find(M.EFFORTS, options.effort) and options.effort or "",
  }
end

function M.setOptions(model: string, effort: string)
  noctalia.state.set(M.KEY_OPTIONS, { model = model, effort = effort })
end

-- "YYYY-MM-DD" of a moment, in local time.
function M.dayOf(ms: number): string
  return noctalia.formatTime("%Y-%m-%d", ms // 1000)
end

-- The day's label with "Today"/"Tomorrow" in front when it is one of those.
function M.dayLabel(date: string, label: string): string
  local now = noctalia.nowMs()
  if date == M.dayOf(now) then
    return `Today · {label}`
  elseif date == M.dayOf(now + 86400000) then
    return `Tomorrow · {label}`
  end
  return label
end

-- "16:30–17:15", as the plan has it.
local function timeRange(startMs: number, endMs: number): string
  return `{noctalia.formatTime("%H:%M", startMs // 1000)}–{noctalia.formatTime("%H:%M", endMs // 1000)}`
end

-- The block as it is once started at `startMs`: just as long, with new labels.
function M.movedBlock(block, startMs: number)
  local moved = table.clone(block)
  moved.start_ms = startMs
  moved.end_ms = startMs + block.end_ms - block.start_ms
  moved.date = M.dayOf(startMs)
  moved.day = noctalia.formatTime("%a %b ", startMs // 1000) .. tostring(tonumber(noctalia.formatTime("%d", startMs // 1000)))
  moved.time = timeRange(moved.start_ms, moved.end_ms)
  moved.class_day = ""
  return moved
end

local BREAK_MS = 10 * 60000 -- GAP_MINUTES in school/config.py
local SHORTEST_MS = 20 * 60000 -- and BLOCK_MINUTES[0]

-- The plan's blocks with one started early among them. One that was going on is
-- over. Later ones in its way start after it and a break, or are left out when
-- that leaves too little of them, as start_early in school/planner.py does it.
local function withStarted(blocks: { any }, started): { any }
  local out = { started }
  local after = started.end_ms + BREAK_MS
  for _, block in ipairs(blocks) do
    if type(block) ~= "table" or type(block.end_ms) ~= "number" or block.uid == started.uid then
      continue
    end
    if block.end_ms <= started.start_ms or block.start_ms >= after then
      table.insert(out, block)
    elseif block.start_ms > started.start_ms and block.end_ms - after >= SHORTEST_MS then
      local rest = table.clone(block)
      rest.start_ms = after
      rest.time = timeRange(after, block.end_ms)
      table.insert(out, rest)
    end
  end
  return out
end

-- Upcoming (and in-progress) blocks of a published plan, in order. A block
-- finished early isn't one: marked done on the timer, or in the plan already
-- because the planner was told in words.
function M.upcomingBlocks(plan): { any }
  local out = {}
  if type(plan) ~= "table" or type(plan.blocks) ~= "table" then
    return out
  end
  local now = noctalia.nowMs()
  local done = noctalia.state.get(M.KEY_DONE)
  done = type(done) == "table" and done or {}
  local started = noctalia.state.get(M.KEY_STARTED)
  local blocks = if type(started) == "table" then withStarted(plan.blocks, started.block) else plan.blocks
  for _, block in ipairs(blocks) do
    if type(block) == "table" and type(block.end_ms) == "number" and block.end_ms > now and not block.missed
      and block.status ~= "done" and not done[block.uid] then
      table.insert(out, block)
    end
  end
  table.sort(out, function(a, b)
    return a.start_ms < b.start_ms
  end)
  return out
end

-- The block in progress, or nil between blocks.
function M.currentBlock(plan, now: number)
  local block = M.upcomingBlocks(plan)[1]
  if block ~= nil and block.start_ms <= now then
    return block
  end
  return nil
end

-- When the block in progress changes next: the end of the current block or
-- the start of the next one. nil when nothing is planned.
function M.nextChange(plan, now: number): number?
  local soonest = nil
  for _, block in ipairs(M.upcomingBlocks(plan)) do
    local at = if block.start_ms > now then block.start_ms else block.end_ms
    soonest = if soonest == nil then at else math.min(soonest, at)
  end
  return soonest
end

-- A span of time, rounded up to the minute: "25 min", "1 h 5 min".
function M.duration(ms: number): string
  local total = math.max(0, math.ceil(ms / 60000))
  if total < 60 then
    return `{total} min`
  end
  local h, m = total // 60, total % 60
  return m == 0 and `{h} h` or `{h} h {m} min`
end

-- How long ago a run started, as "0:42".
function M.elapsed(startedMs: number): string
  local s = math.max(0, math.floor((noctalia.nowMs() - startedMs) / 1000))
  return string.format("%d:%02d", s // 60, s % 60)
end

return M
