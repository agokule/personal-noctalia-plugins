--!nonstrict
-- The study plan: every upcoming block by day, what the planner said last,
-- a box to tell it what changed, and forms to start a block of your own and to
-- change when one starts and ends. The service runs the planner; this panel
-- only renders its state and sends it commands.

local shared = require("./shared.luau")

local isOpen = false
local draft = "" -- kept in noctalia.state too, since the panel is destroyed whenever it loses focus
local boxRev = nil -- which compose.rev `draft` is from
local closeButton = true
-- noctalia stops a call after 25 ms of CPU time, and drawing weeks of blocks in a new
-- panel can take most of that. So it opens with enough to fill it, and the rest
-- follows at the next tick.
local FIRST_BLOCKS = 15
local drawAll = false
local plan = nil -- the published plan, kept because every state.get parses it again
local form = nil -- the form that's open (shared.KEY_FORM)
local formError = nil -- why it can't be saved
local OWN_MINUTES = { min = 5, max = 180, step = 5, default = 45 }

local function tr(key, subst)
  return noctalia.tr(key, subst)
end

local render

local function isRunning(): boolean
  return (noctalia.state.get(shared.KEY_STATUS) or {}).running == true
end

-- Sends the message. The service empties the box once the planner has started.
local function send()
  local text = noctalia.string.trim(draft)
  if not isRunning() and (text ~= "" or #shared.compose().attachments > 0) then
    shared.send(text)
  end
end

-- ── forms ───────────────────────────────────────────────────────────────────

local function setForm(new)
  form = new
  formError = nil
  noctalia.state.set(shared.KEY_FORM, new)
  render()
end

-- Keeps what was typed. It doesn't render, since the text boxes show it already.
local function keep(field: string, value)
  if form ~= nil then
    form[field] = value
    noctalia.state.set(shared.KEY_FORM, form)
  end
end

local function openNew()
  setForm({ kind = "new", rev = math.floor(noctalia.nowMs()), task = "", title = "", notes = "",
    minutes = OWN_MINUTES.default, picked = false })
end

local function openEdit(block)
  setForm({
    kind = "edit",
    rev = math.floor(noctalia.nowMs()),
    uid = block.uid,
    from = noctalia.formatTime("%H:%M", block.start_ms // 1000),
    to = noctalia.formatTime("%H:%M", block.end_ms // 1000),
  })
end

local function taskById(id: string)
  for _, t in ipairs(type(plan) == "table" and plan.tasks or {}) do
    if t.id == id then
      return t
    end
  end
  return nil
end

local function submitNew()
  if form == nil or form.kind ~= "new" then
    return
  end
  if noctalia.string.trim(form.title) == "" and taskById(form.task) == nil then
    formError = tr("new.no_name")
    render()
    return
  end
  shared.newBlock(form.task, form.title, form.notes, form.minutes)
  setForm(nil)
end

local function submitEdit()
  if form == nil or form.kind ~= "edit" then
    return
  end
  for _, block in ipairs(shared.upcomingBlocks(plan)) do
    if block.uid == form.uid then
      local startMs, endMs = shared.typedTimes(block, form.from, form.to, noctalia.nowMs())
      if startMs == nil then
        formError = tr(`edit.{endMs}`)
        render()
      else
        shared.editBlock(block.uid, startMs, endMs)
        setForm(nil)
      end
      return
    end
  end
  setForm(nil) -- it's over, or the plan changed
end

-- ── pieces ──────────────────────────────────────────────────────────────────

local function smallLabel(text: string, color: string?, key: string?)
  return ui.label({ key = key, text = text, fontSize = 11, color = color or "on_surface_variant", maxLines = 6 })
end

local function sectionTitle(text: string)
  return ui.label({ text = text, fontSize = 12, fontWeight = "semibold", color = "on_surface_variant" })
end

-- Starts a block before its time.
local function startButton(block, text: string?)
  return ui.button({
    key = "start",
    text = text,
    glyph = "player-play",
    variant = "ghost",
    controlSize = "sm",
    tooltip = tr("start.tip", { length = shared.duration(block.end_ms - block.start_ms) }),
    onClick = function()
      shared.startBlock(block.uid)
    end,
  })
end

-- Opens the form to change when a block starts and ends, or closes it.
local function editButton(block)
  local open = form ~= nil and form.uid == block.uid
  return ui.button({
    key = "edit",
    glyph = "pencil",
    variant = "ghost",
    controlSize = "sm",
    selected = open,
    tooltip = tr("edit.tip"),
    onClick = function()
      if open then
        setForm(nil)
      else
        openEdit(block)
      end
    end,
  })
end

local function blockRow(block, now: number)
  local current = block.start_ms <= now
  local tip = {}
  if type(block.notes) == "string" and block.notes ~= "" then
    table.insert(tip, block.notes)
  end
  if type(block.task_title) == "string" and block.task_title ~= "" then
    table.insert(tip, `For: {block.task_title}` .. (block.due ~= "" and ` (due {block.due})` or ""))
  end
  local about = {}
  if block.custom then
    table.insert(about, tr("new.own"))
  end
  if block.due ~= "" then
    table.insert(about, tr("panel.due", { due = block.due }))
  end
  local sub = table.concat(about, " · ")
  local children = {
    ui.label({
      text = block.time,
      fontSize = 12,
      fontWeight = current and "semibold" or "normal",
      color = current and "primary" or "on_surface_variant",
      width = 86,
    }),
    ui.column({ key = "what", flexGrow = 1, gap = 2 }, {
      ui.label({ text = block.title, fontSize = 13, color = "on_surface", maxLines = 2 }),
      smallLabel(sub, nil, nil),
    }),
  }
  local buttons = { editButton(block) }
  if not current then
    table.insert(buttons, startButton(block))
  end
  table.insert(children, ui.row({ key = "buttons", gap = 0, align = "center" }, buttons))
  return ui.row({
    key = block.uid,
    gap = 12,
    align = "center",
    paddingH = 10,
    paddingV = 8,
    radius = 10,
    fill = current and "primary/0.18" or "surface_variant/0.5",
    tooltip = #tip > 0 and table.concat(tip, "\n\n") or nil,
  }, children)
end

local function attachmentRow(a)
  return ui.row({ key = `att-{a.path}`, gap = 10, align = "center", paddingH = 8, paddingV = 6, radius = 10,
    fill = "surface_variant/0.5" }, {
    a.image and ui.image({ path = a.path, width = 36, height = 36, radius = 6, fit = "cover" })
      or ui.glyph({ name = "file-text", size = 22, color = "primary" }),
    ui.label({ text = a.name, fontSize = 12, color = "on_surface", maxLines = 1, flexGrow = 1 }),
    ui.button({
      key = "remove",
      glyph = "close",
      variant = "ghost",
      controlSize = "sm",
      tooltip = tr("attach.remove"),
      onClick = function()
        shared.detach(a.path)
      end,
    }),
  })
end

-- "Opus", "High effort", or "Default model" for "".
local function optionLabel(kind: string, value: string): string
  return tr(`options.{kind}.{value == "" and "default" or value}`)
end

-- The model and effort the next run plans with. They're saved, so they stay
-- until changed, and also apply to the launcher's runs.
local function optionsRow()
  local options = shared.options()
  local function choice(kind: string, values: { string }, current: string, pick: (string) -> ())
    local labels, index = {}, 0
    for i, value in ipairs(values) do
      table.insert(labels, optionLabel(kind, value))
      if value == current then
        index = i - 1
      end
    end
    return ui.select({
      key = kind,
      options = labels,
      selectedIndex = index,
      controlSize = "sm",
      flexGrow = 1,
      onChange = function(i)
        pick(values[(tonumber(i) or 0) + 1] or "")
      end,
    })
  end
  return ui.row({ key = "options", gap = 8, align = "center" }, {
    ui.glyph({ name = "sparkles", size = 16, color = "on_surface_variant" }),
    choice("model", shared.MODELS, options.model, function(model)
      shared.setOptions(model, options.effort)
    end),
    choice("effort", shared.EFFORTS, options.effort, function(effort)
      shared.setOptions(options.model, effort)
    end),
  })
end

-- The message's attachments, and why the last one couldn't be added.
local function attachmentsList(compose)
  local rows = {}
  for _, a in ipairs(compose.attachments) do
    table.insert(rows, attachmentRow(a))
  end
  local out = {}
  if #rows > 3 then
    table.insert(out, ui.scroll({ key = "attachments", height = 156, gap = 6, stickToBottom = true }, rows))
  elseif #rows > 0 then
    table.insert(out, ui.column({ key = "attachments", gap = 6 }, rows))
  end
  if type(compose.note) == "string" and compose.note ~= "" then
    table.insert(out, smallLabel(compose.note, "error", "attach-note"))
  end
  return out
end

local function statusCard(plan, status)
  if status.running then
    local children = {
      ui.row({ gap = 8, align = "center" }, {
        ui.glyph({ name = "hourglass", size = 16, color = "primary" }),
        ui.label({
          text = tr("status.running", { elapsed = shared.elapsed(status.startedMs or noctalia.nowMs()) }),
          fontSize = 13,
          color = "primary",
        }),
      }),
    }
    -- The model and effort it was started with, when they aren't the defaults.
    local using = {}
    for _, kind in ipairs({ "model", "effort" }) do
      if type(status[kind]) == "string" and status[kind] ~= "" then
        table.insert(using, optionLabel(kind, status[kind]))
      end
    end
    if #using > 0 then
      table.insert(children, smallLabel(table.concat(using, " · "), "primary", "running-options"))
    end
    if type(status.request) == "string" and status.request ~= "" then
      table.insert(children, smallLabel(tr("status.waiting_text", { text = status.request }), nil, "running-text"))
    end
    if type(status.attachments) == "table" and #status.attachments > 0 then
      local names = {}
      for _, a in ipairs(status.attachments) do
        table.insert(names, a.name)
      end
      table.insert(children, smallLabel(tr("status.files", { names = table.concat(names, ", ") }), nil, "running-files"))
    end
    return ui.column({ gap = 6, padding = 12, radius = 12, fill = "primary/0.1" }, children)
  end

  local last = type(plan) == "table" and plan.last_run or nil
  if type(last) ~= "table" then
    return nil
  end
  local children = {}
  if type(last.request) == "string" and last.request ~= "" then
    table.insert(children, smallLabel(tr("panel.last_request", { text = last.request }), nil, "last-request"))
  end
  if last.ok then
    table.insert(children, ui.markdown({ key = "last-summary", text = last.summary or "" }))
  else
    table.insert(children, ui.label({ text = last.error or "", fontSize = 12, color = "error", maxLines = 8 }))
  end
  return ui.column({ gap = 6, padding = 12, radius = 12, fill = last.ok and "surface_variant/0.6" or "error/0.12" },
    children)
end

-- What to do right now: the block in progress with a bar that fills as it goes
-- on, or else today's next block with a countdown to it.
local function nowCard(upcoming, now: number)
  local block = upcoming[1]
  if block == nil then
    return nil
  end
  local current = block.start_ms <= now
  if not current and block.date ~= shared.dayOf(now) then
    return nil
  end
  local children = {
    ui.row({ gap = 8, align = "center" }, {
      ui.glyph({ name = current and "player-play" or "clock", size = 14, color = "primary" }),
      ui.label({
        text = tr(current and "panel.now" or "panel.next"),
        fontSize = 11,
        fontWeight = "semibold",
        color = "primary",
        flexGrow = 1,
      }),
      ui.label({ text = block.time, fontSize = 11, color = "on_surface_variant" }),
    }),
    ui.label({ text = block.title, fontSize = 15, fontWeight = "semibold", color = "on_surface", maxLines = 2 }),
  }
  if type(block.notes) == "string" and block.notes ~= "" then
    table.insert(children, ui.label({ text = block.notes, fontSize = 12, color = "on_surface", maxLines = 4 }))
  end
  if current then
    local total = math.max(1, block.end_ms - block.start_ms)
    local left = math.max(0, block.end_ms - now)
    table.insert(children, ui.progress({
      key = "now-progress",
      progress = math.clamp((now - block.start_ms) / total, 0, 1),
      height = 6,
      radius = 3,
      fill = "primary",
      track = "primary/0.2",
    }))
    table.insert(children, smallLabel(tr("panel.left", { left = shared.duration(left) }), "primary", "now-left"))
  else
    table.insert(children, ui.row({ key = "next-in", gap = 8, align = "center" }, {
      ui.label({
        text = tr("panel.starts", { start = shared.duration(block.start_ms - now) }),
        fontSize = 11,
        color = "on_surface_variant",
        flexGrow = 1,
      }),
      startButton(block, tr("start.button")),
    }))
  end
  return ui.column({
    key = `now-{block.uid}`,
    gap = 8,
    padding = 14,
    radius = 12,
    fill = current and "primary/0.18" or "surface_variant/0.6",
    border = current and "primary/0.6" or nil,
    borderWidth = current and 1 or nil,
  }, children)
end

-- The buttons under a form, with what's wrong with it next to them.
local function formButtons(text: string, glyph: string, submit: () -> ())
  return ui.row({ key = "form-buttons", gap = 6, align = "center" }, {
    ui.label({ key = "form-error", text = formError or "", fontSize = 11, color = "error", maxLines = 2, flexGrow = 1 }),
    ui.button({
      key = "form-cancel",
      text = tr("form.cancel"),
      variant = "ghost",
      controlSize = "sm",
      onClick = function()
        setForm(nil)
      end,
    }),
    ui.button({ key = "form-ok", text = text, glyph = glyph, variant = "primary", controlSize = "sm", onClick = submit }),
  })
end

local function formCard(key: string, children)
  return ui.column({ key = key, gap = 8, padding = 14, radius = 12, fill = "surface_variant/0.6",
    border = "outline/0.6", borderWidth = 1 }, children)
end

-- A block of your own: which task it's for, its name, what to do in it and how long it lasts.
local function newForm(now: number)
  local tasks = type(plan) == "table" and plan.tasks or {}
  local names, index = {}, #tasks
  for i, t in ipairs(tasks) do
    table.insert(names, t.due_label ~= "" and `{t.title} · {tr("panel.due", { due = t.due_label })}` or t.title)
    if t.id == form.task then
      index = i - 1
    end
  end
  table.insert(names, tr("new.other"))
  local task = taskById(form.task)
  return formCard(`form-{form.rev}`, {
    ui.label({ text = tr("new.title"), fontSize = 13, fontWeight = "semibold", color = "on_surface" }),
    ui.select({
      key = "form-task",
      options = names,
      selectedIndex = form.picked and index or nil,
      placeholder = tr("new.pick"),
      controlSize = "sm",
      onChange = function(i)
        local t = tasks[(tonumber(i) or 0) + 1]
        form.picked = true
        keep("task", t and t.id or "")
        formError = nil
        render()
      end,
    }),
    ui.input({
      key = `form-title-{form.rev}`,
      value = form.title,
      placeholder = task and task.title or tr("new.name"),
      controlSize = "sm",
      focus = true,
      onChange = function(value)
        keep("title", value)
      end,
      onSubmit = function(value)
        keep("title", value)
        submitNew()
      end,
    }),
    ui.input({
      key = `form-notes-{form.rev}`,
      value = form.notes,
      placeholder = tr("new.notes"),
      multiline = true,
      height = 60,
      onChange = function(value)
        keep("notes", value)
      end,
      onSubmit = function(value) -- Ctrl+Enter
        keep("notes", value)
        submitNew()
      end,
    }),
    ui.row({ key = "form-length", gap = 10, align = "center" }, {
      ui.slider({
        key = "form-minutes",
        min = OWN_MINUTES.min,
        max = OWN_MINUTES.max,
        step = OWN_MINUTES.step,
        value = form.minutes,
        flexGrow = 1,
        onChange = function(value)
          keep("minutes", math.floor((tonumber(value) or OWN_MINUTES.default) + 0.5))
          render()
        end,
      }),
      ui.label({
        text = tr("new.length", {
          length = shared.duration(form.minutes * 60000),
          ["until"] = noctalia.formatTime("%H:%M", now // 1000 + form.minutes * 60),
        }),
        fontSize = 12,
        color = "on_surface",
        width = 140,
      }),
    }),
    formButtons(tr("start.button"), "player-play", submitNew),
  })
end

-- When a block starts and ends. Nothing once it's over or the plan doesn't have it anymore.
local function editForm(upcoming)
  local block = nil
  for _, b in ipairs(upcoming) do
    if b.uid == form.uid then
      block = b
    end
  end
  if block == nil then
    return nil
  end
  local function timeInput(field: string, focus: boolean)
    return ui.input({
      key = `form-{field}-{form.rev}`,
      value = form[field],
      placeholder = "17:00",
      controlSize = "sm",
      width = 84,
      focus = focus,
      onChange = function(value)
        keep(field, value)
      end,
      onSubmit = function(value)
        keep(field, value)
        submitEdit()
      end,
    })
  end
  return formCard(`form-{form.rev}`, {
    ui.label({ text = tr("edit.title", { title = block.title }), fontSize = 13, fontWeight = "semibold",
      color = "on_surface", maxLines = 2 }),
    ui.row({ key = "form-times", gap = 8, align = "center" }, {
      ui.label({ text = shared.dayLabel(block.date, block.day), fontSize = 12, color = "on_surface_variant", flexGrow = 1 }),
      timeInput("from", false),
      ui.label({ text = "–", fontSize = 12, color = "on_surface_variant" }),
      timeInput("to", true),
    }),
    formButtons(tr("edit.save"), "check", submitEdit),
  })
end

local function daysList(upcoming, now: number)
  local out = {}
  local currentDay = nil
  for i, block in ipairs(upcoming) do
    if i > FIRST_BLOCKS and not drawAll then
      break
    end
    if block.date ~= currentDay then
      currentDay = block.date
      local classDay = type(block.class_day) == "string" and block.class_day ~= "" and ` · {block.class_day}` or ""
      table.insert(out, ui.label({
        key = `day-{block.date}`,
        text = shared.dayLabel(block.date, block.day) .. classDay,
        fontSize = 13,
        fontWeight = "bold",
        color = "on_surface",
      }))
    end
    table.insert(out, blockRow(block, now))
  end
  if #out == 0 then
    table.insert(out, smallLabel(type(plan) == "table" and tr("panel.nothing") or tr("panel.never"), nil, "empty"))
  end
  return out
end

local function extras(plan)
  local out = {}
  if type(plan) ~= "table" then
    return out
  end
  if type(plan.warnings) == "table" and #plan.warnings > 0 then
    table.insert(out, sectionTitle(tr("panel.warnings")))
    for i, w in ipairs(plan.warnings) do
      table.insert(out, smallLabel(`• {w}`, "error", `warn-{i}`))
    end
  end
  local overrides = {}
  if type(plan.overrides) == "table" then
    for date, o in pairs(plan.overrides) do
      if type(o) == "table" and date >= shared.dayOf(noctalia.nowMs()) then
        table.insert(overrides, { date = date, o = o })
      end
    end
  end
  table.sort(overrides, function(a, b)
    return a.date < b.date
  end)
  if #overrides > 0 then
    table.insert(out, sectionTitle(tr("panel.overrides")))
    for _, item in ipairs(overrides) do
      local o = item.o
      table.insert(out, smallLabel(`• {o.day or item.date}: {o.from}–{o["until"]}, {o.reason or ""}`, nil, `ovr-{item.date}`))
    end
  end
  local ignored = {}
  if type(plan.ignored) == "table" then
    for key, x in pairs(plan.ignored) do
      if type(x) == "table" then
        table.insert(ignored, { key = key, x = x })
      end
    end
  end
  table.sort(ignored, function(a, b)
    return (a.x["until"] or "") < (b.x["until"] or "")
  end)
  if #ignored > 0 then
    table.insert(out, sectionTitle(tr("panel.ignored")))
    for _, item in ipairs(ignored) do
      local x = item.x
      local reason = type(x.reason) == "string" and x.reason ~= "" and `: {x.reason}` or ""
      table.insert(out, smallLabel(`• {x.title or ""} ({x.when or ""}){reason}`, nil, `ign-{item.key}`))
    end
  end
  if type(plan.memory) == "table" and #plan.memory > 0 then
    table.insert(out, sectionTitle(tr("panel.memory")))
    for i, m in ipairs(plan.memory) do
      table.insert(out, smallLabel(`• {m}`, nil, `mem-{i}`))
    end
  end
  return out
end

-- Under the title: when the plan was last changed, and how a sync asked for here went.
local function updatedLabel(plan, sync)
  if sync.running then
    return smallLabel(tr("sync.running"), "primary", "updated")
  elseif sync.ok == false then
    return smallLabel(`{tr("sync.failed")}: {sync.message}`, "error", "updated")
  end
  local parts = {}
  if type(plan) == "table" and type(plan.updated) == "string" then
    table.insert(parts, tr("panel.updated", { when = (plan.updated:gsub("T", " ")) }))
  end
  if sync.ok and shared.dayOf(sync.finishedMs) == shared.dayOf(noctalia.nowMs()) then
    table.insert(parts, tr("sync.at", { time = noctalia.formatTime("%H:%M", sync.finishedMs // 1000) }))
  end
  return smallLabel(table.concat(parts, " · "), nil, "updated")
end

-- ── render ──────────────────────────────────────────────────────────────────

render = function()
  if not isOpen then
    return
  end
  plan = plan or noctalia.state.get(shared.KEY_PLAN)
  local upcoming = shared.upcomingBlocks(plan)
  local status = noctalia.state.get(shared.KEY_STATUS) or {}
  local now = noctalia.nowMs()
  local running = status.running == true

  local sync = noctalia.state.get(shared.KEY_SYNC) or {}
  local header = {
    ui.column({ flexGrow = 1, gap = 2 }, {
      ui.label({ text = tr("title"), fontSize = 16, fontWeight = "bold", color = "on_surface" }),
      updatedLabel(plan, sync),
    }),
    ui.button({
      key = "new",
      glyph = "plus",
      variant = "ghost",
      selected = form ~= nil and form.kind == "new",
      tooltip = tr("new.tip"),
      onClick = function()
        if form ~= nil and form.kind == "new" then
          setForm(nil)
        else
          openNew()
        end
      end,
    }),
    ui.button({
      key = "sync",
      glyph = "cloud-download",
      variant = "ghost",
      tooltip = tr("sync.tip"),
      enabled = not running and not sync.running, -- a run syncs too
      onClick = function()
        shared.sync()
      end,
    }),
    ui.button({
      key = "replan",
      glyph = "refresh",
      variant = "ghost",
      tooltip = tr("panel.replan"),
      enabled = not running,
      onClick = function()
        shared.replan("", false)
        render()
      end,
    }),
  }
  if closeButton then
    table.insert(header, ui.button({
      key = "close",
      glyph = "close",
      variant = "ghost",
      tooltip = tr("panel.close"),
      onClick = function()
        panel.close()
      end,
    }))
  end

  local body = {}
  local card = statusCard(plan, status)
  if card then
    table.insert(body, card)
  end
  for _, node in ipairs(daysList(upcoming, now)) do
    table.insert(body, node)
  end
  local more = (drawAll or #upcoming <= FIRST_BLOCKS) and extras(plan) or {}
  if #more > 0 then
    table.insert(body, ui.separator({ key = "extras-sep" }))
    for _, node in ipairs(more) do
      table.insert(body, node)
    end
  end

  local top = { ui.row({ align = "center", gap = 8 }, header) }
  local now_ = nowCard(upcoming, now)
  if now_ then
    table.insert(top, now_)
  end
  if form ~= nil then
    local open = if form.kind == "new" then newForm(now) else editForm(upcoming)
    if open then
      table.insert(top, open)
    end
  end
  table.insert(top, ui.scroll({ key = "body", flexGrow = 1, gap = 8 }, body))

  local compose = shared.compose()
  if compose.rev ~= boxRev then -- just opened, or the service replaced the text
    boxRev = compose.rev
    draft = noctalia.state.get(shared.KEY_DRAFT) or ""
  end
  local tree = { ui.column({ key = "top", flexGrow = 1, gap = 12 }, top), optionsRow() }
  for _, node in ipairs(attachmentsList(compose)) do
    table.insert(tree, node)
  end
  table.insert(tree,
    ui.input({
      key = `ask-{compose.rev}`,
      value = draft,
      focus = form == nil,
      multiline = true,
      submitOnEnter = true,
      height = 84,
      placeholder = tr("panel.placeholder"),
      enabled = not running,
      onChange = function(value)
        draft = value
        noctalia.state.set(shared.KEY_DRAFT, value)
      end,
      onSubmit = function(value)
        draft = value
        send()
      end,
    }))
  table.insert(tree,
    ui.row({ key = "actions", gap = 4, align = "center" }, {
      ui.button({
        key = "attach",
        text = tr("attach.files"),
        glyph = "paperclip",
        variant = "ghost",
        tooltip = tr("attach.files_tip"),
        enabled = not running,
        onClick = function()
          shared.pickFiles()
          -- The picker would be unusable behind the panel. The service reopens it afterwards.
          if noctalia.commandExists("zenity") then
            panel.close()
          end
        end,
      }),
      ui.button({
        key = "paste",
        text = tr("attach.paste"),
        glyph = "clipboard-plus",
        variant = "ghost",
        tooltip = tr("attach.paste_tip"),
        enabled = not running,
        onClick = function()
          shared.paste()
        end,
      }),
      ui.spacer({ key = "space", flexGrow = 1 }),
      ui.button({
        key = "send",
        text = tr("panel.send"),
        glyph = "send",
        variant = "primary",
        enabled = not running,
        onClick = send,
      }),
    }))
  panel.render(ui.column({ flexGrow = 1, gap = 12, align = "stretch" }, tree))
end

-- ── callbacks ───────────────────────────────────────────────────────────────

noctalia.state.watch(shared.KEY_PLAN, function(value)
  plan = value
  render()
end)
noctalia.state.watch(shared.KEY_STATUS, function()
  render()
end)
noctalia.state.watch(shared.KEY_COMPOSE, function()
  render()
end)
noctalia.state.watch(shared.KEY_CHANGES, function()
  render()
end)
noctalia.state.watch(shared.KEY_SYNC, function()
  render()
end)
noctalia.state.watch(shared.KEY_OPTIONS, function()
  render()
end)

function onOpen(context)
  isOpen = true
  boxRev = nil
  drawAll = false
  form = noctalia.state.get(shared.KEY_FORM)
  formError = nil
  closeButton = noctalia.getSetting("shell.show_close_buttons") ~= false
  noctalia.state.set(shared.KEY_PANEL_OPEN, true)
  panel.setWantsSecondTicks(true)
  render()
end

function onClose()
  isOpen = false
  if shared.compose().note then
    shared.clearNote()
  end
  noctalia.state.set(shared.KEY_PANEL_OPEN, false)
  panel.setWantsSecondTicks(false)
end

-- Once a second while open: the elapsed time while planning, and blocks
-- moving from upcoming to current to gone.
function update()
  drawAll = true
  render()
end
