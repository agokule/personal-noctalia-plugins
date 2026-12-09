--!nonstrict
-- /study <what changed> asks the planner for a new plan; the result comes as a
-- notification. With nothing typed, it lists the next blocks and opens the plan.

local shared = require("./shared.luau")

local MAX_BLOCKS = 5

local lastText = ""

local function tr(key, subst)
  return noctalia.tr(key, subst)
end

function onQuery(query)
  local text = noctalia.string.trim(query or "")
  lastText = text
  local status = noctalia.state.get(shared.KEY_STATUS) or {}
  local running = status.running == true
  local results = {}
  if text ~= "" then
    table.insert(results, {
      id = "ask",
      title = tr("launcher.ask", { text = text }),
      subtitle = running and tr("launcher.busy") or tr("launcher.ask_sub"),
      glyph = "message-circle",
    })
  end
  table.insert(results, {
    id = "open",
    title = tr("launcher.open"),
    subtitle = text == "" and tr("launcher.hint") or nil,
    glyph = "calendar-time",
  })
  if text == "" then
    table.insert(results, {
      id = "replan",
      title = tr("launcher.replan"),
      subtitle = running and tr("launcher.busy") or tr("launcher.replan_sub"),
      glyph = "refresh",
    })
    for i, block in ipairs(shared.upcomingBlocks(noctalia.state.get(shared.KEY_PLAN))) do
      if i > MAX_BLOCKS then
        break
      end
      table.insert(results, {
        id = `block:{block.uid}`,
        title = block.title,
        subtitle = `{shared.dayLabel(block.date, block.day)} · {block.time}`
          .. (block.due ~= "" and ` · {tr("panel.due", { due = block.due })}` or ""),
        glyph = "clock",
      })
    end
  end
  launcher.setResults(query, results)
end

function onActivate(id)
  if id == "ask" then
    if lastText ~= "" then
      shared.replan(lastText, true)
    end
  elseif id == "replan" then
    shared.replan("", true)
  else
    noctalia.togglePanel(shared.PANEL_ID)
  end
end
