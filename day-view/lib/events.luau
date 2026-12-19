--!nonstrict
-- The shell's calendar events for one day, split into timed and all-day ones,
-- placed on the day's wall clock and sorted the way the view lays them out.

local time = require("./time.luau")

-- A CalendarEvent (noctalia.d.luau) copied into plain data, plus where it falls
-- in the day being shown. Recurring events share an id, so `key` adds the start.
export type DayEvent = {
  key: string,
  id: string,
  title: string,
  calendarName: string,
  color: string, -- the calendar's "#rrggbb", "" when unknown
  location: string,
  url: string,
  startMs: number,
  endMs: number,
  allDay: boolean,
  startMin: number, -- wall-clock minutes into the day, clipped to 0..1440
  endMin: number,
}

local M = {}

local function lowerSet(list: { string }?): { [string]: boolean }
  local set = {}
  for _, name in ipairs(list or {}) do
    if type(name) == "string" then
      set[string.lower(name:match("^%s*(.-)%s*$") or name)] = true
    end
  end
  return set
end

local function before(a: DayEvent, b: DayEvent): boolean
  if a.startMs ~= b.startMs then
    return a.startMs < b.startMs
  elseif a.endMs ~= b.endMs then
    return a.endMs > b.endMs -- longer first, so it takes the first lane
  elseif a.title ~= b.title then
    return a.title < b.title
  end
  return a.key < b.key
end

-- The timed and all-day events of `day` among `events` (noctalia.calendarEvents()),
-- leaving out the calendars named in `hidden` (compared without case).
function M.forDay(events: { any }, day: number, hidden: { string }?): ({ DayEvent }, { DayEvent })
  local nextDay = time.addDays(day, 1)
  local dayMs, nextMs = day * 1000, nextDay * 1000
  local skip = lowerSet(hidden)
  local timed, allDay = {}, {}

  for _, e in ipairs(events) do
    if skip[string.lower(e.calendarName or "")] then
      continue
    end
    local startMs = e.startMs
    -- A zero-length event still belongs to the day it starts on.
    local endMs = math.max(e.endMs or startMs, startMs + 1)
    if startMs >= nextMs or endMs <= dayMs then
      continue
    end
    local ev: DayEvent = {
      key = `{e.id}@{startMs}`,
      id = e.id or "",
      title = if e.title ~= nil and e.title ~= "" then e.title else "(No title)",
      calendarName = e.calendarName or "",
      color = e.colorHex or "",
      location = e.location or "",
      url = e.url or "",
      startMs = startMs,
      endMs = e.endMs or startMs,
      allDay = e.allDay == true,
      startMin = time.minuteOf(day, nextDay, startMs / 1000),
      endMin = time.minuteOf(day, nextDay, endMs / 1000),
    }
    table.insert(if ev.allDay then allDay else timed, ev)
  end

  table.sort(timed, before)
  table.sort(allDay, before)
  return timed, allDay
end

return M
