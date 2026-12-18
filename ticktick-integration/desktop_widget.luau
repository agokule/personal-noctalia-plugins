local api = require("./api/requests.luau")
local types = require('./utils/types.luau')
local state = require('./utils/state.luau')
local glyphs = require('./ui/glyphs.luau')
local task_row = require('./ui/clickable-task-row.luau').task_row

function update()
  local data = state.pluginData()

  local tasks = data.today_tasks
  local task_rows: {UiNode} = {
    ui.row(
      {
        key = "root", justify = "space_between", align = "center", minWidth = 5000
      },
      {
        ui.label({
          text = "Tasks (Today)", fontWeight = "bold", flexGrow = 1,
          textAlign = "start", fontSize = 240,
        }),
        ui.button({
          glyph = "plus",
          flexGrow = 0,
          width = 500,
          height = 500,
          glyphSize = 300,
          variant = "secondary",
          onClick = function()
            noctalia.runAsync({ 'noctalia', 'msg', 'panel-toggle', 'launcher', '/tt-new ' })
          end
        })
      }
    )
  }

  for i, task in ipairs(tasks) do
    table.insert(task_rows, task_row(task))
  end

  desktopWidget.render(ui.column( { minHeight = 3000 }, task_rows))
end
