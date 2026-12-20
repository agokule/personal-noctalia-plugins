--!nonstrict
-- Names and helpers shared by the service, panel, launcher and timer.

local M = {}

M.PANEL_ID = "agokule/study-planner:panel"
M.TIMER_ID = "timer" -- the [[layer]] shown during a block, by its local id

-- noctalia.state keys. The service owns "plan" and "status"; the panel and
-- launcher send work to it through "command".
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

-- Upcoming (and in-progress) blocks of a published plan, in order.
function M.upcomingBlocks(plan): { any }
  local out = {}
  if type(plan) ~= "table" or type(plan.blocks) ~= "table" then
    return out
  end
  local now = noctalia.nowMs()
  for _, block in ipairs(plan.blocks) do
    if type(block) == "table" and type(block.end_ms) == "number" and block.end_ms > now and not block.missed then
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
