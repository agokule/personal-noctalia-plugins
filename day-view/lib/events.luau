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
  notes: string, -- the event's notes as plain text, "" when none (see M.notes)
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

-- ── notes ───────────────────────────────────────────────────────────────────

local ENTITIES = { nbsp = " ", amp = "&", lt = "<", gt = ">", quot = '"', apos = "'" }

local function codepoint(n: number?): string?
  if n == nil or n <= 0 or n > 0x10FFFF then
    return nil
  end
  local ok, ch = pcall(utf8.char, n)
  return if ok then ch else nil
end

-- An event's notes (its DESCRIPTION) as plain text, from `description`. No
-- noctalia release passes it to plugins yet (see the README), so this is ""
-- until one does. Google's descriptions are HTML: line breaks, paragraphs and
-- list items become new lines, other tags go and entities are decoded. Text
-- counts as HTML only with a <br> or a closing tag, so plain notes keep an
-- address like <bob@example.com>.
function M.notes(raw: any): string
  if type(raw) ~= "string" then
    return ""
  end
  local text = raw:gsub("\r\n?", "\n")
  if text:find("<[Bb][Rr]%s*/?>") or text:find("</%a[%w]*%s*>") then
    text = text:gsub("<[Bb][Rr]%s*/?>", "\n")
    text = text:gsub("</[Pp]>", "\n\n")
    text = text:gsub("</[Dd][Ii][Vv]>", "\n")
    text = text:gsub("<[Ll][Ii][^>]*>", "\n• ")
    text = text:gsub("<[^>]*>", "")
    text = text:gsub("&#[xX](%x+);", function(hex)
      return codepoint(tonumber(hex, 16))
    end)
    text = text:gsub("&#(%d+);", function(dec)
      return codepoint(tonumber(dec))
    end)
    text = text:gsub("&(%a+);", function(name)
      return ENTITIES[string.lower(name)]
    end)
  end
  text = text:gsub("[ \t]+\n", "\n")
  text = text:gsub("\n\n\n+", "\n\n")
  return text:match("^%s*(.-)%s*$") or ""
end

-- ── one day ─────────────────────────────────────────────────────────────────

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
      notes = M.notes(e.description),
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
