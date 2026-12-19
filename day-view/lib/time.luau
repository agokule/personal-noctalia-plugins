--!nonstrict
-- Day math and the date and time strings the day view shows.
--
-- A day is the epoch second of its local midnight. A minute is a wall-clock
-- minute into a day (0..1440), which is what the timeline positions things by.
-- Names come from tables rather than os.date("%A"), so they don't depend on
-- the C locale, and day arithmetic never goes through os.time(table).

local M = {}

local DAY = 86400

M.WEEKDAYS = { "Sunday", "Monday", "Tuesday", "Wednesday", "Thursday", "Friday", "Saturday" }
M.MONTHS = {
  "January", "February", "March", "April", "May", "June",
  "July", "August", "September", "October", "November", "December",
}

-- ── days ────────────────────────────────────────────────────────────────────

-- Local midnight of the day holding epoch second `t`.
function M.dayStart(t: number): number
  t = math.floor(t)
  local d = os.date("*t", t)
  local start = t - (d.hour * 3600 + d.min * 60 + d.sec)
  -- On a day the clocks change, time since midnight is an hour off the wall clock.
  local hour = os.date("*t", start).hour
  if hour == 23 then
    start += 3600
  elseif hour == 1 then
    start -= 3600
  end
  return start
end

-- The day `n` days after `day` (before, when n is negative).
function M.addDays(day: number, n: number): number
  return M.dayStart(day + n * DAY + DAY // 2)
end

function M.today(): number
  return M.dayStart(os.time())
end

-- 1 = Sunday … 7 = Saturday.
function M.weekday(day: number): number
  return os.date("*t", day).wday
end

-- The first day of the week holding `day`. weekStart is 1 (Sunday) or 2 (Monday).
function M.weekOf(day: number, weekStart: number): number
  return M.addDays(day, -((M.weekday(day) - weekStart) % 7))
end

-- "2026-12-19"
function M.dayKey(day: number): string
  local d = os.date("*t", day)
  return string.format("%04d-%02d-%02d", d.year, d.month, d.day)
end

-- Days since 1970-01-01 of a civil date (Howard Hinnant's days_from_civil).
local function civilDays(y: number, m: number, d: number): number
  if m <= 2 then
    y -= 1
  end
  local era = (if y >= 0 then y else y - 399) // 400
  local yoe = y - era * 400
  local doy = (153 * ((m + 9) % 12) + 2) // 5 + d - 1
  local doe = yoe * 365 + yoe // 4 - yoe // 100 + doy
  return era * 146097 + doe - 719468
end

-- The day "2026-12-19" names, or nil when `s` isn't a date.
function M.parseDayKey(s: string?): number?
  if type(s) ~= "string" then
    return nil
  end
  local y, m, d = s:match("^%s*(%d%d%d%d)%-(%d%d?)%-(%d%d?)%s*$")
  if not y then
    return nil
  end
  y, m, d = tonumber(y), tonumber(m), tonumber(d)
  if m < 1 or m > 12 or d < 1 or d > 31 then
    return nil
  end
  local today = M.today()
  local t = os.date("*t", today)
  return M.addDays(today, civilDays(y, m, d) - civilDays(t.year, t.month, t.day))
end

-- Wall-clock minute of epoch second `t` within `day`, clipped to 0..1440.
-- `nextDay` is M.addDays(day, 1), passed in because callers loop over events.
function M.minuteOf(day: number, nextDay: number, t: number): number
  if t <= day then
    return 0
  elseif t >= nextDay then
    return 1440
  end
  local d = os.date("*t", math.floor(t))
  return d.hour * 60 + d.min + d.sec / 60
end

-- Wall-clock minute of epoch second `t` on its own day.
function M.wallMinute(t: number): number
  local d = os.date("*t", math.floor(t))
  return d.hour * 60 + d.min
end

-- ── clock strings ───────────────────────────────────────────────────────────

-- "10" or "10:30", and "AM"/"PM", for a minute of the day (1440 reads as midnight).
local function clock12(minute: number): (string, string)
  local m = math.floor(minute + 0.5) % 1440
  local h, mm = m // 60, m % 60
  local hour = h % 12
  if hour == 0 then
    hour = 12
  end
  local text = if mm > 0 then string.format("%d:%02d", hour, mm) else tostring(hour)
  return text, if h < 12 then "AM" else "PM"
end

local function clock24(minute: number): string
  local m = math.floor(minute + 0.5) % 1440
  return string.format("%02d:%02d", m // 60, m % 60)
end

-- The gutter label for an hour: ("10", "AM"), (noon, ""), or ("10:00", "").
function M.hourLabel(h: number, use24: boolean, noon: string): (string, string)
  if use24 then
    return clock24(h * 60), ""
  end
  if h % 24 == 12 then
    return noon, ""
  end
  return clock12(h * 60)
end

-- The time in the red pill: "8:54" (no AM/PM, as Apple shows it) or "08:54".
function M.pill(minute: number, use24: boolean): string
  local m = math.floor(minute) % 1440
  if use24 then
    return clock24(m)
  end
  local hour = (m // 60) % 12
  return string.format("%d:%02d", if hour == 0 then 12 else hour, m % 60)
end

-- A time of day on its own: "10 AM", "10:30 AM" or "10:30".
function M.clock(minute: number, use24: boolean): string
  if use24 then
    return clock24(minute)
  end
  local text, half = clock12(minute)
  return `{text} {half}`
end

-- An event's span on a card: "10 – 11AM", "11:30AM – 1PM" or "10:00 – 11:00".
function M.range(startMin: number, endMin: number, use24: boolean): string
  if use24 then
    return `{clock24(startMin)} – {clock24(endMin)}`
  end
  local a, ah = clock12(startMin)
  local b, bh = clock12(endMin)
  if ah == bh then
    return `{a} – {b}{bh}`
  end
  return `{a}{ah} – {b}{bh}`
end

-- ── date strings ────────────────────────────────────────────────────────────

local function short(name: string): string
  return name:sub(1, 3)
end

-- "Saturday — Dec 19, 2026"
function M.dayTitle(day: number): string
  local d = os.date("*t", day)
  return `{M.WEEKDAYS[d.wday]} — {short(M.MONTHS[d.month])} {d.day}, {d.year}`
end

-- "Saturday, Dec 19, 2026"
function M.longDate(t: number): string
  local d = os.date("*t", math.floor(t))
  return `{M.WEEKDAYS[d.wday]}, {short(M.MONTHS[d.month])} {d.day}, {d.year}`
end

-- "Sat, Dec 19"
function M.shortDate(t: number): string
  local d = os.date("*t", math.floor(t))
  return `{short(M.WEEKDAYS[d.wday])}, {short(M.MONTHS[d.month])} {d.day}`
end

-- "December", or "December 2027" outside the current year.
function M.monthTitle(day: number): string
  local d = os.date("*t", day)
  if d.year == os.date("*t", os.time()).year then
    return M.MONTHS[d.month]
  end
  return `{M.MONTHS[d.month]} {d.year}`
end

function M.weekdayName(day: number): string
  return M.WEEKDAYS[M.weekday(day)]
end

-- "45 min", "1 hr 6 min", "3 hr" or "2 days".
function M.duration(minutes: number): string
  local m = math.max(0, math.floor(minutes))
  if m < 1 then
    return "<1 min"
  elseif m < 60 then
    return `{m} min`
  elseif m < 2 * 1440 then
    local h, rest = m // 60, m % 60
    return if rest > 0 then `{h} hr {rest} min` else `{h} hr`
  end
  return `{m // 1440} days`
end

return M
