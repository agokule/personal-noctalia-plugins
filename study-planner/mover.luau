--!nonstrict
-- Moving the timer. The service shows this layer over every screen when the
-- timer's move button is clicked: a copy of the timer follows the pointer from
-- screen to screen, and a click puts the timer down there. The buttons along the
-- top put it in a corner, the middle of an edge, or the middle of that screen
-- instead. With the timer on every screen, only the one it was picked up on is
-- covered, as it goes to the same place on all of them.
--
-- Each screen has its own copy of this script, which only hears about the pointer
-- while it's on that screen. So the one that has it says so in KEY_MOVER_OUTPUT,
-- and the others drop their copy of the timer.
--
-- Pick up and put down, not press and drag: a layer only hears about a button
-- being held down through ui.pixelStream, which needs a process streaming frames
-- to it, and the press would stay with the timer's surface until the release.
-- ui.graph does say where the pointer is over it, so a see-through graph over the
-- screen is how this knows where the pointer is.
--
-- The layer covers the bar too (exclusive_zone = -1), so positions here are from
-- the screen's edges, and so are the margins the timer is put down with.

local shared = require("./shared.luau")
local view = require("./timer_view.luau")

local STRIP = 104 -- the strip along the top with the hint and buttons, above the graph

-- The spot buttons, laid out as the spots are on the screen: the edges each one
-- puts the timer against, and its glyph. Two edges make a corner, one the middle
-- of that edge, and none the middle of the screen.
local SPOTS = {
  { { { "top", "left" }, "arrow-up-left" }, { { "top" }, "arrow-up" }, { { "top", "right" }, "arrow-up-right" } },
  { { { "left" }, "arrow-left" }, { {}, "point-filled" }, { { "right" }, "arrow-right" } },
  { { { "bottom", "left" }, "arrow-down-left" }, { { "bottom" }, "arrow-down" },
    { { "bottom", "right" }, "arrow-down-right" } },
}

local pointer = nil -- { x, y } on this screen, once the pointer has moved over the graph and until it's on another

local function tr(key, subst)
  return noctalia.tr(key, subst)
end

local function screenName(): string
  return layer.outputName() or ""
end

-- This layer's screen, for its size.
local function screen()
  local name = screenName()
  for _, output in ipairs(noctalia.outputs()) do
    if output.name == name then
      return output
    end
  end
  return nil
end

-- Where the timer's top left corner goes with the pointer at (x, y): hanging
-- from the move button, and kept on the screen.
local function spot(x: number, y: number, w: number, h: number): (number, number)
  return math.clamp(math.floor(x - view.GRAB_X), 0, math.max(0, w - view.SIZE)),
    math.clamp(math.floor(y - view.GRAB_Y), 0, math.max(0, h - view.SIZE))
end

-- Puts the timer down where its copy is, measured from the screen's nearest
-- corner, so it stays near that corner when the timer shrinks to a pill or the
-- screen changes size.
local function putDown(w: number, h: number)
  if pointer == nil then -- clicked without moving
    shared.cancelMove()
    return
  end
  local x, y = spot(pointer.x, pointer.y, w, h)
  local anchors, margins = {}, {}
  if y + view.SIZE / 2 <= h / 2 then
    table.insert(anchors, "top")
    margins.top = y
  else
    table.insert(anchors, "bottom")
    margins.bottom = h - y - view.SIZE
  end
  if x + view.SIZE / 2 <= w / 2 then
    table.insert(anchors, "left")
    margins.left = x
  else
    table.insert(anchors, "right")
    margins.right = w - x - view.SIZE
  end
  shared.placeTimer(screenName(), anchors, margins, false)
end

local render

-- The pointer over the graph, from 0 to 1 across it.
local function track(w: number, h: number, nx: string, ny: string)
  pointer = { x = (tonumber(nx) or 0) * w, y = STRIP + (tonumber(ny) or 0) * (h - STRIP) }
  if noctalia.state.get(shared.KEY_MOVER_OUTPUT) ~= screenName() then
    noctalia.state.set(shared.KEY_MOVER_OUTPUT, screenName())
  end
  render()
end

-- A button per spot, three by three, each putting the timer there clear of the bar.
local function spots()
  local rows = {}
  for r, row in ipairs(SPOTS) do
    local buttons = {}
    for c, cell in ipairs(row) do
      local anchors, glyph = cell[1], cell[2]
      table.insert(buttons, ui.button({
        key = `spot-{r}-{c}`,
        glyph = glyph,
        variant = "ghost",
        width = 28,
        height = 24,
        glyphSize = 14,
        onClick = function()
          shared.placeTimer(screenName(), anchors, shared.spotMargins(anchors), true)
        end,
      }))
    end
    table.insert(rows, ui.row({ key = `spots-{r}`, gap = 2 }, buttons))
  end
  return ui.column({ key = "spots", gap = 2, padding = 3, radius = 10, fill = "surface_variant/0.7" }, rows)
end

local function hint()
  local anyScreen = #noctalia.outputs() > 1 and noctalia.getConfig("timer_output") ~= "all"
  return ui.row({
    gap = 12,
    align = "center",
    paddingH = 14,
    paddingV = 6,
    radius = 18,
    fill = "surface",
    border = "primary/0.5",
    borderWidth = 1,
  }, {
    ui.glyph({ name = "arrows-move", size = 16, color = "primary" }),
    ui.label({ text = tr(anyScreen and "mover.hint_screens" or "mover.hint"), fontSize = 13, color = "on_surface" }),
    spots(),
    ui.button({
      key = "reset",
      text = tr("mover.reset"),
      glyph = "arrow-back-up",
      variant = "ghost",
      controlSize = "sm",
      onClick = function()
        shared.resetTimer()
      end,
    }),
    ui.button({
      key = "cancel",
      text = tr("mover.cancel"),
      glyph = "close",
      variant = "ghost",
      controlSize = "sm",
      onClick = function()
        shared.cancelMove()
      end,
    }),
  })
end

render = function()
  local output = screen()
  local now = noctalia.nowMs()
  local block = shared.currentBlock(noctalia.state.get(shared.KEY_PLAN), now)
  if output == nil or block == nil then -- the service takes this away in a moment
    layer.render(ui.column({}, {}))
    return
  end
  local w, h = output.width, output.height

  -- The bottom layer dims the screen and places the copy with spacers.
  local under = {}
  if pointer ~= nil then
    local x, y = spot(pointer.x, pointer.y, w, h)
    under = {
      ui.box({ key = "above", height = y }),
      ui.row({ key = "copy-row", height = view.SIZE }, {
        ui.box({ key = "before", width = x }),
        ui.column({ key = "copy", width = view.SIZE, height = view.SIZE, opacity = 0.9 }, {
          view.card(block, now, nil),
        }),
      }),
    }
  end

  -- The top layer: the hint, and the graph that follows the pointer. The graph
  -- takes no clicks, so they reach the click target around everything.
  local over = {
    ui.row({ key = "strip", height = STRIP, align = "center", justify = "center" }, { hint() }),
    ui.graph({
      key = "track",
      width = w,
      height = h - STRIP,
      values = { 0, 0 },
      color = "#00000000",
      fillOpacity = 0,
      onPointerMove = function(nx, ny)
        track(w, h, nx, ny)
      end,
    }),
  }

  layer.render(ui.column({
    width = w,
    height = h,
    gap = -h,
    onClick = function()
      putDown(w, h)
    end,
  }, {
    ui.column({ key = "under", width = w, height = h, fill = "#00000038" }, under),
    ui.column({ key = "over", width = w, height = h }, over),
  }))
end

noctalia.state.watch(shared.KEY_PLAN, function()
  render()
end)
noctalia.state.watch(shared.KEY_MOVER_OUTPUT, function(output)
  if output ~= screenName() and pointer ~= nil then
    pointer = nil
    render()
  end
end)

-- Every second, for the copy's clock.
function update()
  render()
  noctalia.setUpdateInterval(1000 - noctalia.nowMs() % 1000 + 20)
end

update()
