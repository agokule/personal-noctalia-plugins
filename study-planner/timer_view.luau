--!nonstrict
-- The timer's card and pill. The timer shows them, and the mover shows a copy of
-- the card under the pointer while the timer is being moved.

local shared = require("./shared.luau")

local M = {}

M.SIZE = 256 -- the card is square
local RING = 116
local RING_THICKNESS = 6
local RING_TRACK = "primary/0.18"
local BUTTON = 26
local PADDING = 14
-- Where the move button is in the card, so the copy under the pointer hangs from
-- it as if picked up there. The middle of the card is centered between the text
-- and the bottom, so this is only close; the copy and the timer's new place are
-- worked out from the same point, so they always agree.
M.GRAB_X = PADDING + BUTTON // 2
M.GRAB_Y = M.SIZE - PADDING - BUTTON // 2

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

-- How far into the block `now` is: seconds left, and the part done from 0 to 1.
function M.times(block, now: number): (number, number)
  local left = math.max(0, math.ceil((block.end_ms - now) / 1000))
  local progress = math.clamp((now - block.start_ms) / math.max(1, block.end_ms - block.start_ms), 0, 1)
  return left, progress
end

-- A glyph button, or just its glyph where nothing should take the click.
local function iconButton(key: string, glyph: string, variant: string, onClick: (() -> ())?)
  if onClick == nil then
    return ui.column({ key = key, width = BUTTON, height = BUTTON, align = "center", justify = "center" }, {
      ui.glyph({ name = glyph, size = 13, color = "on_surface" }),
    })
  end
  return ui.button({
    key = key,
    glyph = glyph,
    variant = variant,
    width = BUTTON,
    height = BUTTON,
    glyphSize = 13,
    onClick = onClick,
  })
end

-- Just the time left, as a pill. `expand` is its click.
function M.small(block, now: number, expand: () -> ())
  local left, progress = M.times(block, now)
  return ui.row({
    gap = 8,
    align = "center",
    paddingH = 12,
    paddingV = 8,
    radius = 18,
    fill = "surface",
    border = "primary/0.5",
    borderWidth = 1,
    onClick = expand,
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

-- The whole card. `actions` = { open, done, move, shrink } are its clicks; without
-- them nothing in it takes a click, for the copy under the pointer.
function M.card(block, now: number, actions)
  local left, progress = M.times(block, now)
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

  local text = {
    ui.row({ key = "head", gap = 5, align = "center" }, head),
    ui.label({ key = "title", text = block.title, fontSize = 15, fontWeight = "bold", color = "on_surface",
      maxLines = 2 }),
  }
  if type(block.notes) == "string" and block.notes ~= "" then
    table.insert(text, ui.label({ key = "notes", text = block.notes, fontSize = 11, color = "on_surface_variant",
      maxLines = 2 }))
  end

  -- The ring, with the move button in the bottom left corner and shrink in the
  -- right. Done is above shrink, as far from it as fits.
  local middle = ui.row({ key = "middle", align = "end" }, {
    iconButton("move", "arrows-move", "ghost", actions and actions.move),
    ui.spacer({ key = "left", flexGrow = 1 }),
    ring(block, left, progress),
    ui.spacer({ key = "right", flexGrow = 1 }),
    ui.column({ key = "right-buttons", width = BUTTON, height = RING, justify = "space_between" }, {
      iconButton("done", "check", "primary", actions and actions.done),
      iconButton("shrink", "arrows-minimize", "ghost", actions and actions.shrink),
    }),
  })

  return ui.column({
    width = M.SIZE,
    height = M.SIZE,
    gap = 8,
    padding = PADDING,
    radius = 16,
    fill = "surface",
    border = "primary/0.5",
    borderWidth = 1,
    onClick = actions and actions.open,
  }, {
    ui.column({ key = "text", gap = 4 }, text),
    ui.column({ key = "middle-box", flexGrow = 1, justify = "center" }, { middle }),
  })
end

return M
