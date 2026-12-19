--!nonstrict
-- What the desktop widget and the panel agree on.

local M = {}

M.PANEL_ID = "agokule/day-view:panel"

-- Set by the desktop widget (details = "panel") just before it opens the panel:
-- { event = DayEvent, day = day it was clicked on, at = noctalia.nowMs() }.
-- The panel shows that event when it opens within OPEN_WINDOW_MS of `at`, and
-- right away if it's already open.
M.KEY_OPEN = "open_event"
M.OPEN_WINDOW_MS = 10000

-- How often the timeline moves its current-time line.
M.TICK_MS = 30000

return M
