--!nonstrict
-- Names and helpers shared by the service, panel and launcher.

local M = {}

M.PANEL_ID = "agokule/study-planner:panel"

-- noctalia.state keys. The service owns "plan" and "status"; the panel and
-- launcher send work to it through "command".
M.KEY_PLAN = "plan"
M.KEY_STATUS = "status"
M.KEY_COMMAND = "command"
M.KEY_PANEL_OPEN = "panel_open"

-- Asks the service to replan. `text` is what to tell the planner ("" for a
-- plain replan). With `notify`, the result is also shown as a notification.
function M.replan(text: string, notify: boolean)
  noctalia.state.set(M.KEY_COMMAND, {
    action = "replan",
    text = text,
    notify = notify,
    requestId = `r{math.floor(noctalia.nowMs())}`,
  })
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
