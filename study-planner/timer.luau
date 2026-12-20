--!nonstrict
-- A small window in a corner of the screen while a study block is going on:
-- what to work on, how long is left, and how long it has gone on so far. It's a
-- layer, above every window, so it can't be covered up. The service shows it
-- when a block starts and hides it when the block ends or the panel opens.
--
-- Clicking it opens the panel. The button shrinks it to just the time left,
-- until the next block starts.

local shared = require("./shared.luau")

local SIZE = 236 -- the window is square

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

local function setSmall(uid: string?)
  noctalia.state.set(shared.KEY_TIMER_SMALL, uid or "")
end

-- Just the time left, as a pill.
local function small(block, left: number)
  return ui.row({
    gap = 8,
    align = "center",
    paddingH = 14,
    paddingV = 8,
    radius = 18,
    fill = "surface",
    border = "primary/0.5",
    borderWidth = 1,
    onClick = function()
      setSmall(nil)
    end,
  }, {
    ui.glyph({ name = "hourglass", size = 16, color = "primary" }),
    ui.label({ text = clock(left), fontSize = 16, fontWeight = "bold", color = "primary" }),
    ui.label({ text = tr("timer.left"), fontSize = 12, color = "on_surface_variant" }),
  })
end

local function full(block, left: number, spent: number, progress: number)
  local details = {}
  if type(block.notes) == "string" and block.notes ~= "" then
    table.insert(details, ui.label({ key = "notes", text = block.notes, fontSize = 11, color = "on_surface_variant",
      maxLines = 3 }))
  end
  if type(block.due) == "string" and block.due ~= "" then
    table.insert(details, ui.row({ key = "due", gap = 5, align = "center" }, {
      ui.glyph({ name = "calendar-due", size = 12, color = "tertiary" }),
      ui.label({ text = tr("timer.due", { due = block.due }), fontSize = 11, color = "tertiary" }),
    }))
  end

  local children = {
    ui.row({ key = "head", gap = 6, align = "center" }, {
      ui.glyph({ name = "player-play", size = 13, color = "primary" }),
      ui.label({ text = block.time, fontSize = 11, fontWeight = "semibold", color = "primary", flexGrow = 1 }),
      ui.button({
        key = "shrink",
        glyph = "arrows-minimize",
        variant = "ghost",
        width = 24,
        height = 24,
        glyphSize = 13,
        onClick = function()
          setSmall(block.uid)
        end,
      }),
    }),
    ui.label({ key = "title", text = block.title, fontSize = 15, fontWeight = "bold", color = "on_surface",
      maxLines = 2 }),
  }
  for _, node in ipairs(details) do
    table.insert(children, node)
  end
  table.insert(children, ui.spacer({ key = "space", flexGrow = 1 }))
  table.insert(children, ui.row({ key = "times", align = "end" }, {
    ui.column({ gap = 0, flexGrow = 1 }, {
      ui.label({ text = clock(left), fontSize = 30, fontWeight = "bold", color = "primary" }),
      ui.label({ text = tr("timer.left"), fontSize = 11, color = "on_surface_variant" }),
    }),
    ui.column({ gap = 0, align = "end" }, {
      ui.label({ text = clock(spent), fontSize = 16, fontWeight = "semibold", color = "on_surface" }),
      ui.label({ text = tr("timer.spent"), fontSize = 11, color = "on_surface_variant" }),
    }),
  }))
  table.insert(children, ui.progress({
    key = "progress",
    progress = progress,
    height = 6,
    radius = 3,
    fill = "primary",
    track = "primary/0.2",
  }))

  return ui.column({
    width = SIZE,
    height = SIZE,
    gap = 6,
    padding = 14,
    radius = 16,
    fill = "surface",
    border = "primary/0.5",
    borderWidth = 1,
    onClick = function()
      noctalia.togglePanel(shared.PANEL_ID)
    end,
  }, children)
end

local function render()
  local now = noctalia.nowMs()
  local block = shared.currentBlock(noctalia.state.get(shared.KEY_PLAN), now)
  if block == nil then -- the block just ended; the service hides this in a moment
    layer.render(ui.column({}, {}))
    return
  end
  local left = math.max(0, math.ceil((block.end_ms - now) / 1000))
  local spent = math.max(0, math.floor((now - block.start_ms) / 1000))
  local progress = math.clamp((now - block.start_ms) / math.max(1, block.end_ms - block.start_ms), 0, 1)
  if noctalia.state.get(shared.KEY_TIMER_SMALL) == block.uid then
    layer.render(small(block, left))
  else
    layer.render(full(block, left, spent, progress))
  end
end

noctalia.state.watch(shared.KEY_PLAN, function()
  render()
end)
noctalia.state.watch(shared.KEY_TIMER_SMALL, function()
  render()
end)

-- Every second, just after the second turns, so the two clocks never skip one.
function update()
  render()
  noctalia.setUpdateInterval(1000 - noctalia.nowMs() % 1000 + 20)
end

update()
