--!nonstrict
-- A calendar icon in the bar that opens the day view panel. Its tooltip lists
-- what's left of today: the all-day events, then every event that hasn't ended.

local time = require("./lib/time.luau")
local view = require("./lib/view.luau")
local shared = require("./lib/shared.luau")

local MAX_ROWS = 8

-- The tooltip: rows of time → title, or a line saying why there are none.
-- Always something, since clearTooltip() with no tooltip set crashed the timer
-- plugin's widget.
local function tooltip(): any
  local ctx = view.context()
  local data, problem = view.load(time.today(), ctx)
  if data == nil then
    return problem
  end

  local now = noctalia.nowMs()
  local rows = {}
  for _, e in ipairs(data.allDay) do
    table.insert(rows, { key = noctalia.tr("view.all_day"), value = e.title })
  end
  for _, e in ipairs(data.timed) do
    if e.endMs > now then
      local range = time.range(time.wallMinute(e.startMs / 1000), time.wallMinute(e.endMs / 1000), ctx.use24)
      table.insert(rows, { key = range, value = e.title })
    end
  end

  if #rows == 0 then
    return noctalia.tr("bar.nothing_left")
  elseif #rows > MAX_ROWS then
    local more = #rows - (MAX_ROWS - 1)
    rows = table.move(rows, 1, MAX_ROWS - 1, 1, {})
    table.insert(rows, { key = "", value = noctalia.tr("view.more", { count = more }) })
  end
  return rows
end

function update()
  barWidget.setGlyph("calendar")
  barWidget.setTooltip(tooltip())
end

function onClick()
  noctalia.togglePanel(shared.PANEL_ID)
end

noctalia.setUpdateInterval(shared.TICK_MS)
update()
