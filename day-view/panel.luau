--!nonstrict
-- The day view in a panel: the month and its week, the day's all-day events, a
-- scrolling 24-hour timeline, and an event's details once it's clicked.
--
--   noctalia msg panel-toggle agokule/day-view:panel [YYYY-MM-DD]
--
-- Keys: ←/→ the day before/after, t today, Backspace back from the details.

local time = require("./lib/time.luau")
local view = require("./lib/view.luau")
local shared = require("./lib/shared.luau")

-- The timeline scrolls so this many px, from an hour before now (or half an
-- hour before the day's first event), are in view. Kept under the height of
-- the scroll area, so the reveal lines that hour up near the top.
local REVEAL_SPAN = 440

local isOpen = false
local day = time.today()
local selected = nil -- the DayEvent whose details are showing
local allDayOpen = false -- every all-day event listed, not only the first three

local render

local function show(d: number)
  day = d
  selected = nil
  allDayOpen = false
  render()
end

local function select(e)
  selected = e
  render()
end

local function back()
  selected = nil
  render()
end

local function hourHeight(): number
  return math.clamp(tonumber(noctalia.getConfig("hour_height")) or 56, 24, 160)
end

-- ── render ──────────────────────────────────────────────────────────────────

local function dayView(ctx, now: number, today: number)
  local nav = {
    prevWeek = function()
      show(time.addDays(day, -7))
    end,
    nextWeek = function()
      show(time.addDays(day, 7))
    end,
    today = function()
      show(today)
    end,
  }
  local children = {
    view.header(day, today, ctx, nav),
    view.weekStrip(day, today, ctx, show),
    view.rule("rule-top"),
    view.dateTitle(day),
    view.rule("rule-bottom"),
  }

  local data, problem = view.load(day, ctx)
  if data == nil then
    table.insert(children, view.notice(problem))
    return children
  end

  local strip = view.allDay(data.allDay, ctx, select, if allDayOpen then nil else 3, function()
    allDayOpen = true
    render()
  end)
  if strip ~= nil then
    table.insert(children, strip)
  end

  local nowMin = nil
  local target
  if day == today then
    nowMin = time.minuteOf(day, time.addDays(day, 1), now)
    target = nowMin - 60
  else
    local first = data.timed[1]
    target = (if first ~= nil then first.startMin else 8 * 60) - 30
  end
  local revealKey = `reveal-{time.dayKey(day)}`
  table.insert(children, ui.scroll({ key = "timeline-scroll", flexGrow = 1, revealKey = revealKey }, {
    view.timeline(data.timed, ctx, {
      fromMin = 0,
      toMin = 1440,
      hourH = hourHeight(),
      nowMin = nowMin,
      onSelect = select,
      reveal = { key = revealKey, min = math.max(0, target), span = REVEAL_SPAN },
    }),
  }))
  return children
end

function render()
  if not isOpen then
    return
  end
  local ctx = view.context()
  local now = os.time()
  local today = time.today()

  if selected ~= nil then
    panel.render(ui.column({ flexGrow = 1 }, {
      ui.scroll({ key = "detail-scroll", flexGrow = 1 }, {
        view.detail(selected, ctx, { backText = time.weekdayName(day), onBack = back, now = now }),
      }),
    }))
    return
  end
  panel.render(ui.column({ flexGrow = 1, gap = 8 }, dayView(ctx, now, today)))
end

-- ── host callbacks ──────────────────────────────────────────────────────────

-- The event the desktop widget asked to show, if it asked just now.
local function pendingEvent()
  local pending = noctalia.state.get(shared.KEY_OPEN)
  if type(pending) ~= "table" or pending.event == nil then
    return nil
  end
  if noctalia.nowMs() - (tonumber(pending.at) or 0) > shared.OPEN_WINDOW_MS then
    return nil
  end
  return pending
end

function onOpen(context)
  isOpen = true
  day = time.parseDayKey(context) or time.today()
  selected = nil
  allDayOpen = false
  local pending = pendingEvent()
  if pending ~= nil then
    day = tonumber(pending.day) or day
    selected = pending.event
    noctalia.state.set(shared.KEY_OPEN, { at = 0 }) -- shown; don't show it again on the next open
  end
  noctalia.setUpdateInterval(shared.TICK_MS)
  render()
end

function onClose()
  isOpen = false
end

function update()
  render()
end

function onKey(chord, pressed)
  if pressed ~= true and pressed ~= "true" then
    return
  end
  if chord == "left" and selected == nil then
    show(time.addDays(day, -1))
  elseif chord == "right" and selected == nil then
    show(time.addDays(day, 1))
  elseif chord == "t" then
    show(time.today())
  elseif chord == "backspace" and selected ~= nil then
    back()
  end
end

-- The desktop widget clicked an event while the panel was already open.
noctalia.state.watch(shared.KEY_OPEN, function(value)
  if isOpen and type(value) == "table" and value.event ~= nil then
    day = tonumber(value.day) or day
    selected = value.event
    render()
  end
end)
