local api = require("./api/requests.luau")
local types = require('./utils/types.luau')
local state = require('./utils/state.luau')
local glyphs = require('./ui/glyphs.luau')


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
          width = 20,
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
    local task_id = task.id
    local project_id = task.projectId
    table.insert(task_rows, ui.row(
      {
        key = task.id, justify = "space_between",
        align = "center", minWidth = 5000,
        onClick = function()
          noctalia.notify('clicked!', task_id)
          api.complete_tasks({
            projectId = project_id,
            taskIds = { task_id }
          }, function(res: HttpResponse)
            if res.status < 200 or res.status >= 300 then
              noctalia.notifyError("Ticktick complete task failed: " .. res.status, res.body)
              return
            end

            noctalia.state.set('should_update', true)
          end)
        end
      },
      {
        ui.glyph({ name = glyphs.unfinished_task, size = 200, flexGrow = 0 }),
        ui.spacer({ width = 50, height = 10, flexGrow = 0}),
        ui.label({ text = task.title, flexGrow = 1, fontSize = 200, textAlign = 'start' })
      }
    ))
  end

  desktopWidget.render(ui.column( { minHeight = 3000 }, task_rows))
end
