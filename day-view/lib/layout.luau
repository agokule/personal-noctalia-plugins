--!nonstrict
-- Where each timed event goes on the timeline: its pixel span, and its lane
-- when events overlap. Events that overlap, directly or through a chain, form a
-- cluster, and a cluster's width is split evenly between its lanes.
--
-- Pure: no host API, so it can be tested offline.

export type Scale = {
  fromMin: number, -- first minute shown (0 in the panel, the window start in the widget)
  toMin: number, -- last minute shown
  hourH: number, -- px per hour
  top: number, -- px above fromMin, so the first hour label isn't cut in half
  height: number, -- total px, the bottom padding included
  minH: number, -- shortest card, so a 5-minute event still has room for its title
}

export type Placed = {
  event: any, -- events.DayEvent
  y: number, -- px from the top of the timeline
  h: number,
  lane: number, -- 1-based
}

export type Cluster = {
  top: number,
  bottom: number,
  lanes: number,
  items: { Placed },
}

local M = {}

-- A scale for the minutes fromMin..toMin, with `pad` px above and below.
function M.scale(fromMin: number, toMin: number, hourH: number, pad: number, minH: number): Scale
  local s = { fromMin = fromMin, toMin = toMin, hourH = hourH, top = pad, height = 0, minH = minH }
  s.height = M.y(s, toMin) + pad
  return s
end

-- The pixel row of a wall-clock minute, rounded so lines stay sharp.
function M.y(s: Scale, minute: number): number
  return math.floor(s.top + (minute - s.fromMin) * s.hourH / 60 + 0.5)
end

local function visible(s: Scale, e): boolean
  if e.startMin >= s.toMin then
    return false
  end
  -- Overlaps the window, or is a zero-length event right at its start.
  return e.endMin > s.fromMin or e.startMin >= s.fromMin
end

-- Clusters of the events in `events` (sorted by start) that fall inside the scale.
function M.place(events: { any }, s: Scale): { Cluster }
  local placed: { Placed } = {}
  for _, e in ipairs(events) do
    if not visible(s, e) then
      continue
    end
    -- One px of air above and below, so back-to-back events show the line between them.
    local y = M.y(s, math.max(e.startMin, s.fromMin)) + 1
    local bottom = M.y(s, math.min(e.endMin, s.toMin)) - 1
    local h = math.max(bottom - y, s.minH)
    if y + h > s.height then
      y = math.max(0, s.height - h)
      h = math.min(h, s.height)
    end
    table.insert(placed, { event = e, y = y, h = h, lane = 1 })
  end

  table.sort(placed, function(a, b)
    if a.y ~= b.y then
      return a.y < b.y
    elseif a.h ~= b.h then
      return a.h > b.h
    end
    return a.event.key < b.event.key
  end)

  local clusters: { Cluster } = {}
  local current = nil
  local laneEnds = {}
  for _, p in ipairs(placed) do
    if current == nil or p.y >= current.bottom then
      current = { top = p.y, bottom = p.y + p.h, lanes = 0, items = {} }
      laneEnds = {}
      table.insert(clusters, current)
    end
    local lane = #laneEnds + 1
    for i, ends in ipairs(laneEnds) do
      if ends <= p.y then
        lane = i
        break
      end
    end
    laneEnds[lane] = p.y + p.h
    p.lane = lane
    current.lanes = math.max(current.lanes, lane)
    current.bottom = math.max(current.bottom, p.y + p.h)
    table.insert(current.items, p)
  end
  return clusters
end

return M
