--!nonstrict
-- The day view as a desktop tile: the month and its week, the day's all-day
-- events, and a window of its hours. Clicking an event shows its details in the
-- tile, or in the panel (the `details` setting).
--
-- A desktop widget can't scroll, so the window is `hours` long and starts an
-- hour before now on today, and at the first event's hour on other days. The
-- tile keeps one size whatever it shows, since the shell scales its content to
-- the box the user drew.

local time = require("./lib/time.luau")
local view = require("./lib/view.luau")
local shared = require("./lib/shared.luau")

local IDLE_RESET = 5 * 60 -- seconds on another day (or on a detail) before going back to today
local PADDING = 14 -- around the tile's content
local NOTES_CHAR_W = 6.6 -- px, about the average width of a 13px character in the notes
local NOTES_INSET = 24 -- px, the notes block's padding on both sides

local day = time.today()
local selected = nil -- the DayEvent whose details are showing
local touched = 0 -- epoch second of the last click

local render

local function setting(key: string, default: number, lo: number, hi: number): number
  return math.clamp(math.floor(tonumber(noctalia.getConfig(key)) or default), lo, hi)
end

local function touch()
  touched = os.time()
end

local function show(d: number)
  day = d
  selected = nil
  touch()
  render()
end

-- Opens the panel on `context` (a day key), or the event in KEY_OPEN.
local function openPanel(context: string?)
  local argv = { "noctalia", "msg", "panel-open", shared.PANEL_ID }
  if context ~= nil then
    table.insert(argv, context)
  end
  if not noctalia.runAsync(argv) then
    noctalia.togglePanel(shared.PANEL_ID)
  end
end

local function openInPanel(e)
  noctalia.state.set(shared.KEY_OPEN, { event = e, day = day, at = noctalia.nowMs() })
  openPanel(nil)
end

local function select(e)
  touch()
  if noctalia.getConfig("details") == "panel" then
    openInPanel(e)
    return
  end
  selected = e
  render()
end

local function tileWidth(): number
  return setting("width", 340, 220, 1200)
end

-- ── render ──────────────────────────────────────────────────────────────────

local function body(ctx, now: number, today: number, opts)
  local height = view.timelineHeight(opts.toMin - opts.fromMin, opts.hourH)
  if selected ~= nil then
    local e = selected
    return view.detail(e, ctx, {
      compact = true,
      backText = time.weekdayName(day),
      onBack = function()
        selected = nil
        touch()
        render()
      end,
      now = now,
      lineChars = math.max(10, (tileWidth() - 2 * PADDING - NOTES_INSET) // NOTES_CHAR_W),
      -- The tile can't scroll, so the rest of the notes are in the panel.
      onMore = function()
        touch()
        openInPanel(e)
      end,
    })
  end

  local data, problem = view.load(day, ctx)
  if data == nil then
    return view.notice(problem, height)
  end

  local nowMin = if day == today then time.minuteOf(day, time.addDays(day, 1), now) else nil
  local hours = (opts.toMin - opts.fromMin) // 60
  opts.fromMin, opts.toMin = view.window(day, today, data.timed, hours, nowMin or 0)
  opts.nowMin = nowMin
  opts.onSelect = select

  local parts = {}
  local strip = view.allDay(data.allDay, ctx, select, 2, function()
    openPanel(time.dayKey(day))
  end)
  if strip ~= nil then
    table.insert(parts, strip)
  end
  table.insert(parts, view.timeline(data.timed, ctx, opts))
  return ui.column({ key = "day", gap = 4 }, parts)
end

function render()
  local ctx = view.context()
  local now = os.time()
  local today = time.today()
  if (day ~= today or selected ~= nil) and now - touched > IDLE_RESET then
    day = today
    selected = nil
  end

  local hours = setting("hours", 6, 2, 24)
  local opts = { fromMin = 0, toMin = hours * 60, hourH = setting("hour_height", 44, 24, 120) }
  local nav = {
    prev = function()
      show(time.addDays(day, -1))
    end,
    next = function()
      show(time.addDays(day, 1))
    end,
    today = function()
      show(today)
    end,
  }

  local children = { view.header(day, today, ctx, nav, true) }
  if noctalia.getConfig("show_week") ~= false then
    table.insert(children, view.weekStrip(day, today, ctx, show, true))
  end
  table.insert(children, view.rule("rule-top"))
  table.insert(children, view.dateTitle(day, true))
  table.insert(children, view.rule("rule-bottom"))
  -- Fixed height and clipped, so the tile doesn't change size between views.
  table.insert(children, ui.column({ key = "body", height = view.timelineHeight(opts.toMin - opts.fromMin, opts.hourH), clip = true }, {
    body(ctx, now, today, opts),
  }))

  desktopWidget.render(ui.column({
    key = "root",
    width = tileWidth(),
    fill = "surface",
    radius = 18,
    border = "outline_variant",
    borderWidth = 1,
    padding = PADDING,
    gap = 8,
  }, children))
end

function update()
  render()
end

noctalia.setUpdateInterval(shared.TICK_MS)
render()
