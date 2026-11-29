local api = require("./api/requests.luau")
local types = require('./utils/types.luau')
local state = require('./utils/state.luau')

function update()
  desktopWidget.render(ui.row(
    { key = "root" },
    {
      ui.label({
        text = "Ticktick Tasks", fontSize = 8, fontWeight = "normal", color = color
      }),
    }
  ))
end
