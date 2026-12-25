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
-- Blocks the student just started, made or changed the times of, until the plan has them
-- that way, oldest first: { id, kind, block, now, sendAt, sent }. `kind` is "start" (one
-- started before its time), "new" (one of their own) or "edit" (new times), `block` the
-- block as it is now, and `now` when that was. They show at once this way, while the
-- script takes a few seconds, or longer when it has to wait for a run. The service owns it.
M.KEY_CHANGES = "changes"
-- The form that's open in the panel, which lives here for the same reason as the draft:
-- { kind = "new", rev, task, title, notes, minutes, picked }, `task` being "" for work that
-- isn't in the plan and `picked` whether one was chosen yet, or { kind = "edit", rev, uid, from, to }. The panel owns it.
M.KEY_FORM = "form"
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

-- Starts a block of the student's own, for `minutes`. `task` is the ID of one of the plan's
-- tasks, or "" for something else.
function M.newBlock(task: string, title: string, notes: string, minutes: number)
  command({ action = "new", task = task, title = title, notes = notes, minutes = minutes })
end

-- Changes when a block starts and ends.
function M.editBlock(uid: string, startMs: number, endMs: number)
  command({ action = "edit", uid = uid, startMs = startMs, endMs = endMs })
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

-- The block at other times, with new labels.
function M.placed(block, startMs: number, endMs: number)
  local placed = table.clone(block)
  placed.start_ms = startMs
  placed.end_ms = endMs
  placed.time = timeRange(startMs, endMs)
  if placed.date ~= M.dayOf(startMs) then
    placed.date = M.dayOf(startMs)
    placed.day = noctalia.formatTime("%a %b ", startMs // 1000) .. tostring(tonumber(noctalia.formatTime("%d", startMs // 1000)))
    placed.class_day = ""
  end
  return placed
end

M.SHORTEST_OWN_MS = 5 * 60000 -- OUTSIDE_MINUTES in school/config.py
local BREAK_MS = 10 * 60000 -- GAP_MINUTES
local SHORTEST_MS = 20 * 60000 -- and BLOCK_MINUTES[0]

-- The blocks with one that was started, made or changed among them. One that was going on,
-- or that starts before it, ends where it starts. Later ones in its way start after it and a
-- break. Either is left out when that leaves too little of it, as make_way in
-- school/planner.py does it.
local function withMoved(blocks: { any }, moved, now: number): { any }
  local out = { moved }
  local after = moved.end_ms + BREAK_MS
  for _, block in ipairs(blocks) do
    if type(block) ~= "table" or type(block.end_ms) ~= "number" or block.uid == moved.uid then
      continue
    end
    if block.end_ms <= moved.start_ms or block.start_ms >= after then
      table.insert(out, block)
      continue
    end
    local from, to = after, block.end_ms
    if block.start_ms <= now or block.start_ms < moved.start_ms then
      from, to = block.start_ms, moved.start_ms
    end
    if to - from >= (if block.start_ms <= now then M.SHORTEST_OWN_MS else SHORTEST_MS) then
      local rest = table.clone(block)
      rest.start_ms = from
      rest.end_ms = to
      rest.time = timeRange(from, to)
      table.insert(out, rest)
    end
  end
  return out
end

-- Minutes from midnight of a time as someone would type it: "17:45", "1745", "17", "5:45 pm".
-- nil when it isn't one.
function M.parseTime(text: string): number?
  local s = text:lower():gsub("[%s%.]", "")
  local h, m, half = s:match("^(%d%d?):?(%d%d)([ap]?)m?$")
  if h == nil then
    h, half = s:match("^(%d%d?)([ap]?)m?$")
    m = "0"
  end
  local hour, minute = tonumber(h), tonumber(m)
  if hour == nil or minute == nil or minute > 59 then
    return nil
  end
  if half ~= "" then
    if hour < 1 or hour > 12 then
      return nil
    end
    hour = hour % 12 + (half == "p" and 12 or 0)
  end
  return hour < 24 and hour * 60 + minute or nil
end

-- When a block starts and ends with these times typed in, on the day it's on. nil and why
-- not (an "edit.*" translation) when they don't work.
function M.typedTimes(block, from: string, to: string, now: number): (number?, any)
  local first, last = M.parseTime(from), M.parseTime(to)
  if first == nil or last == nil then
    return nil, "bad_time"
  end
  if last <= first and first >= 20 * 60 and last < 4 * 60 then
    last += 24 * 60 -- past midnight
  end
  local s = block.start_ms // 1000
  local was = (tonumber(noctalia.formatTime("%H", s)) or 0) * 60 + (tonumber(noctalia.formatTime("%M", s)) or 0)
  local startMs = block.start_ms + (first - was) * 60000
  local endMs = startMs + (last - first) * 60000
  if endMs <= startMs then
    return nil, "backwards"
  elseif endMs - startMs < M.SHORTEST_OWN_MS then
    return nil, "too_short"
  elseif endMs <= now and block.start_ms > now then
    return nil, "over"
  end
  return startMs, endMs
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
  local changes = noctalia.state.get(M.KEY_CHANGES)
  local blocks = plan.blocks
  for _, change in ipairs(type(changes) == "table" and changes or {}) do
    blocks = withMoved(blocks, change.block, change.now)
  end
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
