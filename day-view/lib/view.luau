--!nonstrict
-- The day view's ui.* trees, shared by the panel and the desktop widget: the
-- month header and week strip, the timeline, the all-day row, and an event's
-- details.
--
-- The timeline stacks three full-size layers (a column with gap = -height, as
-- the community cookie-clock plugin does): the hour grid, the current-time
-- line, and the event cards on top, so the grid shows through their tinted
-- fill. ui.* has no absolute positioning, so each layer is a column of
-- transparent spacers and the things it shows, every height computed here.
-- Only the top layer has click targets.

local time = require("./time.luau")
local layout = require("./layout.luau")
local events = require("./events.luau")

local M = {}

local LABEL_H = 17 -- odd, so the 1px hour line lands on a whole pixel
local NOW_H = 16
local PAD = 10 -- above the first hour and below the last, for half a label
local MIN_CARD = 20
local DEFAULT_ACCENT = "#ff3b30"

local function tr(key: string, subst: { [string]: any }?): string
  return noctalia.tr(key, subst)
end

-- ── context ─────────────────────────────────────────────────────────────────

export type Context = {
  accent: string,
  onAccent: string, -- text on an accent fill
  use24: boolean,
  weekStart: number, -- 1 Sunday, 2 Monday
  dark: boolean,
  hidden: { string },
  gutterW: number,
}

-- Whether "Automatic" means a 24-hour clock: whatever the bar's clock widget
-- shows, or [shell].time_format when that clock shows no time.
local function shellUses24(): boolean
  for _, fmt in ipairs({ noctalia.getSetting("widget.clock.format"), noctalia.timeFormat() }) do
    if type(fmt) == "string" then
      if fmt:find("%%[Ilpr]") then
        return false
      elseif fmt:find("%%[HkRT]") then
        return true
      end
    end
  end
  return true
end

-- The plugin-level settings and theme facts every tree needs.
function M.context(): Context
  local accent = noctalia.getConfig("accent")
  if type(accent) ~= "string" or accent == "" then
    accent = DEFAULT_ACCENT
  end
  local role = accent:match("^([%a_]+)")
  local onAccent = if role ~= nil then "on_" .. role else "#ffffff"

  local clock = noctalia.getConfig("clock")
  local use24
  if clock == "12h" then
    use24 = false
  elseif clock == "24h" then
    use24 = true
  else
    use24 = shellUses24()
  end

  return {
    accent = accent,
    onAccent = onAccent,
    use24 = use24,
    weekStart = if noctalia.getConfig("week_start") == "monday" then 2 else 1,
    dark = noctalia.isDarkMode(),
    hidden = noctalia.getConfig("hidden_calendars") or {},
    gutterW = if use24 then 50 else 46,
  }
end

-- The day's events, or nil and why there's nothing to show.
function M.load(day: number, ctx: Context): ({ timed: { any }, allDay: { any } }?, string?)
  local all = noctalia.calendarEvents()
  if all == nil then
    if noctalia.getSetting("calendar.enabled") == false then
      return nil, tr("view.calendars_off")
    end
    return nil, tr("view.not_synced")
  end
  local timed, allDay = events.forDay(all, day, ctx.hidden)
  return { timed = timed, allDay = allDay }, nil
end

-- ── colors ──────────────────────────────────────────────────────────────────

local function hexOf(r: number, g: number, b: number): string
  local function c(v)
    return math.clamp(math.floor(v + 0.5), 0, 255)
  end
  return string.format("#%02x%02x%02x", c(r), c(g), c(b))
end

-- A card's colors from its calendar's: a tint for the fill, the color itself
-- for the bar, and a shade of it that reads on the tint.
function M.eventColors(color: string, ctx: Context): { fill: string, bar: string, text: string }
  local r, g, b = (color or ""):match("^#?(%x%x)(%x%x)(%x%x)")
  if r == nil then
    return { fill = "primary/0.2", bar = "primary", text = "primary" }
  end
  r, g, b = tonumber(r, 16), tonumber(g, 16), tonumber(b, 16)
  local target = if ctx.dark then 255 else 0
  local t = if ctx.dark then 0.55 else 0.45
  return {
    fill = hexOf(r, g, b) .. (if ctx.dark then "4d" else "33"),
    bar = hexOf(r, g, b),
    text = hexOf(r + (target - r) * t, g + (target - g) * t, b + (target - b) * t),
  }
end

-- ── small pieces ────────────────────────────────────────────────────────────

-- A column `height` px tall showing each item ({ y, h, node }, sorted by y) at
-- its y, with transparent boxes between them. Every node must be `h` px tall.
local function stack(items, height: number, props)
  local children = {}
  local cursor = 0
  for _, it in ipairs(items) do
    local y = math.max(it.y, cursor)
    if y > cursor then
      table.insert(children, ui.box({ height = y - cursor }))
    end
    table.insert(children, it.node)
    cursor = y + it.h
  end
  if height > cursor then
    table.insert(children, ui.box({ height = height - cursor }))
  end
  props.height = height
  return ui.column(props, children)
end

local function rule(key: string)
  return ui.box({ key = key, height = 1, fill = "outline_variant" })
end
M.rule = rule

-- Accent-colored text and/or glyph that acts like a button, as Apple's do.
local function link(key: string, text: string?, glyph: string?, onClick, ctx: Context, size: number?, enabled: boolean?)
  local on = enabled ~= false
  local color = if on then ctx.accent else "outline"
  local fontSize = size or 15
  local children = {}
  if glyph then
    table.insert(children, ui.glyph({ name = glyph, size = fontSize + 5, color = color }))
  end
  if text then
    table.insert(children, ui.label({ text = text, fontSize = fontSize, color = color, maxLines = 1 }))
  end
  return ui.row({
    key = key,
    gap = 1,
    align = "center",
    paddingH = 4,
    paddingV = 3,
    radius = 8,
    onClick = if on then onClick else nil,
  }, children)
end

-- ── header ──────────────────────────────────────────────────────────────────

-- "December" in the accent color, with ‹ Today › on the right.
-- nav = { prev, today, next }, each a function. ‹ and › move a day; the week strip
-- is there for longer jumps.
function M.header(day: number, today: number, ctx: Context, nav, compact: boolean?)
  local size = if compact then 13 else 15
  return ui.row({ key = "header", align = "center" }, {
    ui.label({
      text = time.monthTitle(day),
      fontSize = if compact then 17 else 21,
      fontWeight = "semibold",
      color = ctx.accent,
      maxLines = 1,
      flexGrow = 1,
    }),
    link("prev", nil, "chevron-left", nav.prev, ctx, size),
    link("today", tr("view.today"), nil, nav.today, ctx, size, day ~= today),
    link("next", nil, "chevron-right", nav.next, ctx, size),
  })
end

-- The week holding `day`: weekday initials over dates, the chosen day in a
-- filled circle (accent when it's today), today's date in the accent color.
function M.weekStrip(day: number, today: number, ctx: Context, onPick, compact: boolean?)
  local first = time.weekOf(day, ctx.weekStart)
  local size = if compact then 28 else 34
  local cells = {}
  for i = 0, 6 do
    local d = time.addDays(first, i)
    local wd = time.weekday(d)
    local weekend = wd == 1 or wd == 7
    local isDay, isToday = d == day, d == today
    local fill, color = nil, nil
    if isDay then
      fill = if isToday then ctx.accent else "on_surface"
      color = if isToday then ctx.onAccent else "surface"
    else
      color = if isToday then ctx.accent elseif weekend then "on_surface_variant" else "on_surface"
    end
    table.insert(cells, ui.column({
      key = `day-{i}`,
      flexGrow = 1,
      align = "center",
      gap = 3,
      onClick = function()
        onPick(d)
      end,
    }, {
      ui.label({
        text = time.WEEKDAYS[wd]:sub(1, 1),
        fontSize = if compact then 9 else 10,
        color = if weekend then "outline" else "on_surface_variant",
      }),
      ui.column({ width = size, height = size, radius = size / 2, fill = fill, align = "center", justify = "center" }, {
        ui.label({
          text = tostring(os.date("*t", d).day),
          fontSize = if compact then 15 else 19,
          fontWeight = if isDay or isToday then "semibold" else "normal",
          color = color,
        }),
      }),
    }))
  end
  return ui.row({ key = "week" }, cells)
end

-- "Saturday — Dec 19, 2026"
function M.dateTitle(day: number, compact: boolean?)
  return ui.label({
    key = "date-title",
    text = time.dayTitle(day),
    fontSize = if compact then 13 else 15,
    fontWeight = "semibold",
    color = "on_surface",
    textAlign = "center",
    maxLines = 1,
  })
end

-- A centered message in place of the timeline.
function M.notice(text: string, height: number?)
  return ui.column({
    key = "notice",
    height = height,
    flexGrow = if height == nil then 1 else nil,
    align = "center",
    justify = "center",
    gap = 8,
    padding = 16,
  }, {
    ui.glyph({ name = "calendar-off", size = 28, color = "outline" }),
    ui.label({ text = text, fontSize = 13, color = "on_surface_variant", textAlign = "center", maxLines = 4 }),
  })
end

-- ── all-day row ─────────────────────────────────────────────────────────────

-- The day's all-day events under the date, one chip each. Past `max`, a
-- "N more" chip calls onMore. nil when there are none.
function M.allDay(list: { any }, ctx: Context, onSelect, max: number?, onMore)
  if #list == 0 then
    return nil
  end
  local chips = {}
  for i, e in ipairs(list) do
    if max ~= nil and i > max then
      table.insert(chips, ui.row({ key = "all-day-more", height = 20, paddingH = 6, align = "center", onClick = onMore }, {
        ui.label({ text = tr("view.more", { count = #list - max }), fontSize = 11, color = "on_surface_variant" }),
      }))
      break
    end
    local c = M.eventColors(e.color, ctx)
    table.insert(chips, ui.row({
      key = `all-day-{e.key}`,
      height = 20,
      fill = c.fill,
      radius = 4,
      paddingH = 6,
      align = "center",
      onClick = function()
        onSelect(e)
      end,
    }, {
      ui.label({ text = e.title, fontSize = 12, fontWeight = "semibold", color = c.text, maxLines = 1, flexGrow = 1 }),
    }))
  end
  return ui.row({ key = "all-day", align = "start", gap = 2 }, {
    ui.row({ width = ctx.gutterW, height = 20, paddingH = 6, justify = "end", align = "center" }, {
      ui.label({ text = tr("view.all_day"), fontSize = 10, color = "on_surface_variant" }),
    }),
    ui.column({ flexGrow = 1, gap = 2 }, chips),
  })
end

-- ── timeline ────────────────────────────────────────────────────────────────

-- An hour's label in the gutter and its line across the rest.
local function hourRow(h: number, showText: boolean, ctx: Context)
  local main, suffix = time.hourLabel(h, ctx.use24, tr("view.noon"))
  local text = {}
  if showText then
    local noon = suffix == "" and not ctx.use24
    table.insert(text, ui.label({
      text = main,
      fontSize = 11,
      fontWeight = if noon then "semibold" else "normal",
      color = "on_surface_variant",
    }))
    if suffix ~= "" then
      table.insert(text, ui.label({ text = suffix, fontSize = 8.5, color = "outline" }))
    end
  end
  return ui.row({ key = `hour-{h}`, height = LABEL_H, align = "center" }, {
    ui.row({ width = ctx.gutterW, paddingH = 6, gap = 2, justify = "end", align = "end" }, text),
    ui.box({ height = 1, flexGrow = 1, fill = "outline_variant" }),
  })
end

-- The red pill with the time, and its line across.
local function nowRow(nowMin: number, ctx: Context)
  return ui.row({ key = "now-row", height = NOW_H, align = "center" }, {
    ui.row({ width = ctx.gutterW, justify = "end", align = "center" }, {
      ui.row({ height = NOW_H, paddingH = 5, radius = NOW_H / 2, fill = ctx.accent, align = "center" }, {
        ui.label({ text = time.pill(nowMin, ctx.use24), fontSize = 11, fontWeight = "semibold", color = ctx.onAccent }),
      }),
    }),
    ui.box({ height = 2, flexGrow = 1, fill = ctx.accent }),
  })
end

-- One event: a tinted card with the calendar's color as a bar down its left
-- edge, then as much of title, location and time as its height fits. In a
-- narrow lane (`shared`, beside overlapping events) the title gets the room.
local function eventCard(p, ctx: Context, onSelect, shared: boolean)
  local e = p.event
  local c = M.eventColors(e.color, ctx)
  local padV = if p.h >= 26 then 3 else 1
  local lines = math.max(1, (p.h - 2 * padV) // 15)
  local showTime = lines >= (if shared then 3 else 2)
  local showPlace = lines >= (if shared then 4 else 3) and e.location ~= ""
  local titleLines = math.clamp(lines - (if showTime then 1 else 0) - (if showPlace then 1 else 0), 1, 4)

  local texts = {
    ui.label({ key = "title", text = e.title, fontSize = 12.5, fontWeight = "semibold", color = c.text, maxLines = titleLines }),
  }
  if showPlace then
    table.insert(texts, ui.label({ key = "place", text = e.location, fontSize = 11, color = c.text, maxLines = 1 }))
  end
  if showTime then
    local s, en = time.wallMinute(e.startMs / 1000), time.wallMinute(e.endMs / 1000)
    local range = ui.label({ key = "time", text = time.range(s, en, ctx.use24), fontSize = 11, color = c.text, maxLines = 1 })
    if shared then
      -- On its own, so the column's width bounds it and it ends in "…" rather than mid-letter.
      table.insert(texts, range)
    else
      table.insert(texts, ui.row({ key = "time-row", gap = 3, align = "center" }, {
        ui.glyph({ name = "clock", size = 11, color = c.text }),
        range,
      }))
    end
  end

  return ui.row({
    key = `event-{e.key}`,
    height = p.h,
    fill = c.fill,
    radius = 5,
    paddingH = if shared then 3 else 4,
    paddingV = padV,
    gap = if shared then 4 else 6,
    clip = true,
    onClick = function()
      onSelect(e)
    end,
  }, {
    ui.box({ width = 3, radius = 2, fill = c.bar }),
    ui.column({ flexGrow = 1 }, texts),
  })
end

-- Overlapping events side by side, one column per lane.
local function clusterRow(cluster, ctx: Context, onSelect)
  local height = cluster.bottom - cluster.top
  local lanes = {}
  for lane = 1, cluster.lanes do
    local items = {}
    for _, p in ipairs(cluster.items) do
      if p.lane == lane then
        table.insert(items, { y = p.y - cluster.top, h = p.h, node = eventCard(p, ctx, onSelect, cluster.lanes > 1) })
      end
    end
    table.insert(lanes, stack(items, height, { key = `lane-{lane}`, flexGrow = 1 }))
  end
  return ui.row({ key = `cluster-{cluster.items[1].event.key}`, height = height, gap = 2 }, lanes)
end

export type TimelineOptions = {
  fromMin: number,
  toMin: number,
  hourH: number,
  nowMin: number?, -- the current minute, when the day shown is today
  onSelect: (any) -> (),
  -- Panel only: an invisible marker from `min` down `span` px, for ui.scroll's
  -- revealKey to bring into view.
  reveal: { key: string, min: number, span: number }?,
}

-- The hours fromMin..toMin with the day's timed events on them,
-- M.timelineHeight(toMin - fromMin, hourH) px tall.
function M.timeline(timed: { any }, ctx: Context, opts: TimelineOptions)
  local s = layout.scale(opts.fromMin, opts.toMin, opts.hourH, PAD, MIN_CARD)
  local height = s.height
  local nowMin = opts.nowMin
  local nowY = nil
  if nowMin ~= nil and nowMin >= opts.fromMin and nowMin <= opts.toMin then
    nowY = layout.y(s, nowMin)
  end
  local layers = {}

  local hours = {}
  for h = math.ceil(opts.fromMin / 60), math.floor(opts.toMin / 60) do
    local y = layout.y(s, h * 60)
    -- Apple hides the hour the time pill would sit on.
    local showText = nowY == nil or math.abs(y - nowY) >= LABEL_H - 3
    table.insert(hours, { y = y - (LABEL_H - 1) // 2, h = LABEL_H, node = hourRow(h, showText, ctx) })
  end
  table.insert(layers, stack(hours, height, { key = "grid" }))

  if nowY ~= nil and nowMin ~= nil then
    local item = { y = nowY - NOW_H // 2, h = NOW_H, node = nowRow(nowMin, ctx) }
    table.insert(layers, stack({ item }, height, { key = "now" }))
  end

  local clusters = {}
  for _, cluster in ipairs(layout.place(timed, s)) do
    table.insert(clusters, {
      y = cluster.top,
      h = cluster.bottom - cluster.top,
      node = clusterRow(cluster, ctx, opts.onSelect),
    })
  end
  local top = {}
  local gutter = ctx.gutterW + 2
  if opts.reveal ~= nil then
    local y = math.clamp(layout.y(s, opts.reveal.min), 0, height - 1)
    local span = math.clamp(opts.reveal.span, 1, height - y)
    local marker = { y = y, h = span, node = ui.box({ key = opts.reveal.key, height = span }) }
    table.insert(top, stack({ marker }, height, { key = "reveal", width = 1 }))
    gutter -= 1
  end
  table.insert(top, ui.box({ key = "gutter", width = gutter }))
  table.insert(top, stack(clusters, height, { key = "cards", flexGrow = 1 }))
  table.insert(top, ui.box({ key = "edge", width = 3 }))
  table.insert(layers, ui.row({ key = "events", height = height }, top))

  return ui.column({ key = "timeline", height = height, gap = -height }, layers)
end

-- The height of a timeline `minutes` long.
function M.timelineHeight(minutes: number, hourH: number): number
  return layout.scale(0, minutes, hourH, PAD, MIN_CARD).height
end

-- The minutes the desktop widget shows, `hours` long: from an hour before now
-- on today, else from the first timed event's hour (8 AM on an empty day).
function M.window(day: number, today: number, timed: { any }, hours: number, nowMin: number): (number, number)
  local startH
  if day == today then
    startH = math.floor(nowMin / 60) - 1
  elseif #timed > 0 then
    startH = math.floor(timed[1].startMin / 60)
  else
    startH = 8
  end
  startH = math.clamp(startH, 0, math.max(0, 24 - hours))
  return startH * 60, math.min(24, startH + hours) * 60
end

-- ── details ─────────────────────────────────────────────────────────────────

-- The two lines under the title: the date, then the times (or the first and
-- last day of a multi-day event).
local function whenLines(e, ctx: Context): (string, string)
  local s = e.startMs / 1000
  local en = math.max(e.endMs / 1000, s)
  local lastDay = time.dayStart(math.max(en - 1, s))
  local sameDay = time.dayStart(s) == lastDay
  if e.allDay then
    if sameDay then
      return time.longDate(s), tr("detail.all_day")
    end
    return tr("detail.from", { when = time.shortDate(s) }), tr("detail.to", { when = time.shortDate(lastDay) })
  end
  local from, to = time.clock(time.wallMinute(s), ctx.use24), time.clock(time.wallMinute(en), ctx.use24)
  if sameDay then
    return time.longDate(s), tr("detail.from_to", { from = from, to = to })
  end
  return tr("detail.from", { when = `{time.shortDate(s)}, {from}` }), tr("detail.to", { when = `{time.shortDate(en)}, {to}` })
end

-- "starts in 1 hr 6 min", "now · 34 min left", "ended 2 hr ago", and its color.
local function relative(e, now: number, ctx: Context): (string, string)
  local s = e.startMs / 1000
  local en = math.max(e.endMs / 1000, s)
  if e.allDay then
    local today = time.dayStart(now)
    local first, last = time.dayStart(s), time.dayStart(math.max(en - 1, s))
    if today >= first and today <= last then
      return tr("detail.today"), ctx.accent
    elseif today < first then
      local n = math.floor((first - today) / 86400 + 0.5)
      return if n == 1 then tr("detail.tomorrow") else tr("detail.in_days", { count = n }), "on_surface_variant"
    end
    local n = math.floor((today - last) / 86400 + 0.5)
    return if n == 1 then tr("detail.yesterday") else tr("detail.days_ago", { count = n }), "on_surface_variant"
  end
  if now < s then
    local minutes = math.ceil((s - now) / 60)
    return tr("detail.starts_in", { duration = time.duration(minutes) }), if minutes <= 60 then ctx.accent else "on_surface_variant"
  elseif now < en then
    return tr("detail.now_left", { duration = time.duration(math.ceil((en - now) / 60)) }), ctx.accent
  end
  return tr("detail.ended_ago", { duration = time.duration((now - en) / 60) }), "on_surface_variant"
end

local function factRow(key: string, label: string, right)
  local children = { ui.label({ text = label, fontSize = 13, color = "on_surface", flexGrow = 1 }) }
  for _, node in ipairs(right) do
    table.insert(children, node)
  end
  return ui.row({ key = key, height = 40, align = "center", gap = 8 }, children)
end

-- Lines of notes the compact (desktop) details show before "Show more".
local NOTES_LINES = 3

-- About how many lines `text` wraps to at `perLine` characters a line.
local function wrappedLines(text: string, perLine: number): number
  local n = 0
  for line in (text .. "\n"):gmatch("(.-)\n") do
    n += math.max(1, math.ceil((utf8.len(line) or #line) / perLine))
  end
  return n
end

-- "Notes", and the event's notes below it. Compact, they stop after
-- NOTES_LINES lines and "Show more" calls onMore.
local function notesBlock(text: string, ctx: Context, compact: boolean, lineChars: number?, onMore)
  local head = { ui.label({ text = tr("detail.notes"), fontSize = 13, color = "on_surface", flexGrow = 1 }) }
  local cut = compact and wrappedLines(text, lineChars or 40) > NOTES_LINES
  if cut and onMore ~= nil then
    table.insert(head, link("notes-more", tr("detail.show_more"), nil, onMore, ctx, 13))
  end
  return ui.column({ key = "notes", fill = "surface_container", radius = 10, paddingH = 12, paddingV = 10, gap = 4 }, {
    ui.row({ key = "notes-head", align = "center", gap = 8 }, head),
    ui.label({
      key = "notes-text",
      text = text,
      fontSize = 13,
      color = "on_surface_variant",
      maxLines = if compact then NOTES_LINES else nil,
    }),
  })
end

export type DetailOptions = {
  backText: string,
  onBack: () -> (),
  now: number, -- epoch seconds
  compact: boolean?,
  lineChars: number?, -- about how many characters fit on a line of notes, compact
  onMore: (() -> ())?, -- "Show more" on notes cut short, compact
}

-- An event's details, like Apple's event page: title, location, when, how
-- long until it starts or ends, its calendar, its link and its notes.
function M.detail(e, ctx: Context, opts: DetailOptions)
  local c = M.eventColors(e.color, ctx)
  local compact = opts.compact == true
  local line1, line2 = whenLines(e, ctx)
  local rel, relColor = relative(e, opts.now, ctx)

  local head = {
    ui.label({ text = e.title, fontSize = if compact then 17 else 21, fontWeight = "bold", color = "on_surface", maxLines = 4 }),
  }
  if e.location ~= "" then
    table.insert(head, ui.label({ text = e.location, fontSize = 13, color = "on_surface_variant", maxLines = 3 }))
  end

  local facts = {
    factRow("calendar", tr("detail.calendar"), {
      ui.box({ width = 10, height = 10, radius = 5, fill = c.bar }),
      ui.label({ text = e.calendarName, fontSize = 13, color = "on_surface_variant", maxLines = 1 }),
    }),
  }
  if e.url ~= "" then
    table.insert(facts, rule("link-rule"))
    table.insert(facts, factRow("link", tr("detail.link"), {
      ui.label({
        text = (e.url:gsub("^%a+://", "")),
        fontSize = 12,
        color = "on_surface_variant",
        maxLines = 1,
        maxWidth = if compact then 140 else 220,
      }),
      link("copy-link", nil, "copy", function()
        noctalia.copyToClipboard(e.url, "text/plain")
      end, ctx, 12),
      link("open-link", tr("detail.open"), nil, function()
        noctalia.runAsync({ "xdg-open", e.url })
      end, ctx, 13),
    }))
  end

  local sections = {
    ui.row({ key = "back-row" }, {
      link("back", opts.backText, "chevron-left", opts.onBack, ctx, if compact then 13 else 15),
      ui.spacer({ flexGrow = 1 }),
    }),
    ui.column({ key = "head", gap = 3, paddingH = 4 }, head),
    ui.column({ key = "when", gap = 2, paddingH = 4 }, {
      ui.label({ text = line1, fontSize = 13, color = "on_surface" }),
      ui.label({ text = line2, fontSize = 13, color = "on_surface_variant" }),
      ui.label({ text = rel, fontSize = 12, fontWeight = "semibold", color = relColor }),
    }),
    ui.column({ key = "facts", fill = "surface_container", radius = 10, paddingH = 12 }, facts),
  }
  -- An event handed over from an older version of the widget has no notes.
  if e.notes ~= nil and e.notes ~= "" then
    table.insert(sections, notesBlock(e.notes, ctx, compact, opts.lineChars, opts.onMore))
  end
  return ui.column({ key = `detail-{e.key}`, gap = if compact then 10 else 16 }, sections)
end

return M
