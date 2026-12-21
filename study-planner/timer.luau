--!nonstrict
-- A small window in a corner of the screen while a study block is going on:
-- what to work on, and a ring that fills up as the block goes on, with the time
-- left and the block's length in it. It's a layer, above every window, so it
-- can't be covered up. The service shows it when a block starts and hides it
-- when the block ends or the panel opens.
--
-- Clicking it opens the panel. Its buttons mark the block as done, when the work
-- took less time than planned, pick it up to move it (see mover.luau), and shrink
-- it to just the time left until the next block starts. The card itself is in
-- timer_view.luau.

local shared = require("./shared.luau")
local view = require("./timer_view.luau")

local function setSmall(uid: string?)
  noctalia.state.set(shared.KEY_TIMER_SMALL, uid or "")
end

local function render()
  local now = noctalia.nowMs()
  local block = shared.currentBlock(noctalia.state.get(shared.KEY_PLAN), now)
  if block == nil then -- the block just ended; the service hides this in a moment
    layer.render(ui.column({}, {}))
    return
  end
  if noctalia.state.get(shared.KEY_TIMER_SMALL) == block.uid then
    layer.render(view.small(block, now, function()
      setSmall(nil)
    end))
    return
  end
  layer.render(view.card(block, now, {
    open = function()
      noctalia.togglePanel(shared.PANEL_ID)
    end,
    done = function()
      shared.finishBlock(block.uid)
    end,
    move = function()
      shared.moveTimer(layer.outputName() or "")
    end,
    shrink = function()
      setSmall(block.uid)
    end,
  }))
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
