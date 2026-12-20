--!nonstrict
-- A small window in a corner of the screen while a study block is going on:
-- what to work on, and a ring that fills up as the block goes on, with the time
-- left and the block's length in it. It's a layer, above every window, so it
-- can't be covered up. The service shows it when a block starts and hides it
-- when the block ends or the panel opens.
--
-- Clicking it opens the panel. The button shrinks it to just the time left,
-- until the next block starts.

local shared = require("./shared.luau")

local SIZE = 256 -- the window is square
local RING = 116
local RING_THICKNESS = 6
local RING_TRACK = "primary/0.18"

local function tr(key, subst)
  return noctalia.tr(key, subst)
end

-- "4:05", or "1:04:05" from an hour on.
local function clock(seconds: number): string
  local h, m, s = seconds // 3600, seconds // 60 % 60, seconds % 60
  if h > 0 then
    return string.format("%d:%02d:%02d", h, m, s)
  end
  return string.format("%d:%02d", m, s)
end

-- ui.ring (API 55), a circular gauge that fills clockwise from 12 o'clock.
-- noctalia.d.luau doesn't declare it yet.
local function gauge(props)
  return (ui :: any).ring(props)
end

local function setSmall(uid: string?)
  noctalia.state.set(shared.KEY_TIMER_SMALL, uid or "")
end

-- Just the time left, as a pill.
local function small(left: number, progress: number)
  return ui.row({
    gap = 8,
    align = "center",
    paddingH = 12,
    paddingV = 8,
    radius = 18,
    fill = "surface",
    border = "primary/0.5",
    borderWidth = 1,
    onClick = function()
      setSmall(nil)
    end,
  }, {
    gauge({ progress = progress, thickness = 3, fill = "primary", track = RING_TRACK, width = 18, height = 18 }),
    ui.label({ text = clock(left), fontSize = 16, fontWeight = "bold", color = "primary" }),
    ui.label({ text = tr("timer.left"), fontSize = 12, color = "on_surface_variant" }),
  })
end

-- The ring, with the time left and the block's length in the middle. The labels
-- are stacked on top of it: a column of two RING-tall children with a gap of
-- -RING puts them in the same spot.
local function ring(block, left: number, progress: number)
  return ui.column({ key = "ring", width = RING, height = RING, gap = -RING }, {
    gauge({
      key = "gauge",
      progress = progress,
      thickness = RING_THICKNESS,
      fill = "primary",
      track = RING_TRACK,
      width = RING,
      height = RING,
    }),
    ui.column({ key = "times", width = RING, height = RING, align = "center", justify = "center", gap = 0 }, {
      ui.label({ text = clock(left), fontSize = left >= 3600 and 20 or 24, fontWeight = "bold", color = "primary" }),
      ui.label({
        text = tr("timer.of", { total = shared.duration(block.end_ms - block.start_ms) }),
        fontSize = 11,
        color = "on_surface_variant",
      }),
    }),
  })
end

local function full(block, left: number, progress: number)
  local head = {
    ui.glyph({ name = "player-play", size = 13, color = "primary" }),
    ui.label({ text = block.time, fontSize = 11, fontWeight = "semibold", color = "primary" }),
    ui.spacer({ key = "space", flexGrow = 1 }),
  }
  if type(block.due) == "string" and block.due ~= "" then
    table.insert(head, ui.glyph({ key = "due-glyph", name = "calendar-due", size = 12, color = "tertiary" }))
    table.insert(head, ui.label({ key = "due", text = tr("timer.due", { due = block.due }), fontSize = 11,
      color = "tertiary" }))
  end
  table.insert(head, ui.button({
    key = "shrink",
    glyph = "arrows-minimize",
    variant = "ghost",
    width = 24,
    height = 24,
    glyphSize = 13,
    onClick = function()
      setSmall(block.uid)
    end,
  }))

  local text = {
    ui.row({ key = "head", gap = 5, align = "center" }, head),
    ui.label({ key = "title", text = block.title, fontSize = 15, fontWeight = "bold", color = "on_surface",
      maxLines = 2 }),
  }
  if type(block.notes) == "string" and block.notes ~= "" then
    table.insert(text, ui.label({ key = "notes", text = block.notes, fontSize = 11, color = "on_surface_variant",
      maxLines = 2 }))
  end

  return ui.column({
    width = SIZE,
    height = SIZE,
    gap = 8,
    padding = 14,
    radius = 16,
    fill = "surface",
    border = "primary/0.5",
    borderWidth = 1,
    onClick = function()
      noctalia.togglePanel(shared.PANEL_ID)
    end,
  }, {
    ui.column({ key = "text", gap = 4 }, text),
    ui.column({ key = "middle", flexGrow = 1, align = "center", justify = "center" }, { ring(block, left, progress) }),
  })
end

local function render()
  local now = noctalia.nowMs()
  local block = shared.currentBlock(noctalia.state.get(shared.KEY_PLAN), now)
  if block == nil then -- the block just ended; the service hides this in a moment
    layer.render(ui.column({}, {}))
    return
  end
  local left = math.max(0, math.ceil((block.end_ms - now) / 1000))
  local progress = math.clamp((now - block.start_ms) / math.max(1, block.end_ms - block.start_ms), 0, 1)
  if noctalia.state.get(shared.KEY_TIMER_SMALL) == block.uid then
    layer.render(small(left, progress))
  else
    layer.render(full(block, left, progress))
  end
end

noctalia.state.watch(shared.KEY_PLAN, function()
  render()
end)
noctalia.state.watch(shared.KEY_TIMER_SMALL, function()
  render()
end)

-- Every second, just after the second turns, so the clock never skips one.
function update()
  render()
  noctalia.setUpdateInterval(1000 - noctalia.nowMs() % 1000 + 20)
end

update()
