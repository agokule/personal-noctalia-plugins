local api_types = require('../api/types.luau')
local glyphs = require('./glyphs.luau')
local api = require('../api/requests.luau')

local M = {}

function M.task_row(task: api_types.Task)
  return ui.row(
    {
      key = task.id, justify = "space_between",
      align = "center", minWidth = 5000,
      onClick = function()
        api.complete_tasks({
          projectId = task.projectId,
          taskIds = { task.id or '' }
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
  )
end

return M
