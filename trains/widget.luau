--!nonstrict
-- Trains bar widget: the train's speed, its next stop or the ETA at the
-- destination. Hidden unless the
-- active WiFi is a known and enabled train. Click opens the panel.

local T = require("./lib/trains.luau")
local tr = noctalia.tr

local state = noctalia.state.get("train")

-- The train glyph and the parts, spaced apart. Without a color they keep the
-- ones the user configured for the widget.
local function draw(parts, color)
  local children = { ui.glyph({ name = "train", color = color }) }
  for index, part in parts do
    local content = { ui.label({ text = part.text, color = color, maxLines = 1 }) }
    if part.glyph then
      table.insert(content, 1, ui.glyph({ name = part.glyph, color = color or "primary" }))
    end
    table.insert(children, ui.row({ key = `part-{index}`, gap = 4, align = "center" }, content))
  end
  local container = barWidget.isVertical() and ui.column or ui.row
  barWidget.render(container({ gap = 10, align = "center" }, children))
end

local function render()
  local train = state or {}
  barWidget.setVisible(train.type ~= nil)
  local color = train.error and "error" or train.stale and "on_surface_variant" or nil
  if not train.speed then
    draw({ { text = train.error and tr("widget.error") or "--" } }, color)
    barWidget.setTooltip(train.error and tr("error.fetch") or nil)
    return
  end

  local unit = noctalia.getConfig("unit")
  local stop = train.next and train.stops[train.next]
  local destination = train.destination and train.stops[train.destination]
  local speed = tostring(T.speed(train.speed, unit))
  if not barWidget.isVertical() then
    speed ..= " " .. tr(`unit.{unit}`)
  end
  -- The setting from 0.1 showed the next stop instead of the speed.
  local legacy = noctalia.getConfig("display") == "next_stop"
  draw(T.barParts(train, speed, {
    show_speed = not legacy and noctalia.getConfig("show_speed"),
    show_next_stop = legacy or noctalia.getConfig("show_next_stop"),
    show_destination = noctalia.getConfig("show_destination"),
    show_name = noctalia.getConfig("show_name"),
    show_arrival = noctalia.getConfig("show_arrival"),
    show_time_left = noctalia.getConfig("show_time_left"),
  }, os.time()), color)

  local tooltip = { { tr("label.train"), train.train } }
  if stop then
    table.insert(tooltip, { tr(stop.here and "label.now_at" or "label.next_stop"), `{stop.name} · {T.arrival(stop)}` })
  end
  if destination then
    table.insert(tooltip, { tr("label.destination"), `{destination.name} · {T.eta(destination, os.time())}` })
  end
  if train.data then
    table.insert(tooltip, { tr("label.data"), tr("data.left", { percent = string.format("%.1f", train.data.remaining) }) })
  end
  barWidget.setTooltip(tooltip)
end

noctalia.state.watch("train", function(value)
  state = value
  render()
end)

-- The service pushes changes; this only draws the initial state.
function update()
  noctalia.setUpdateInterval(3600000)
  render()
end

function onClick()
  noctalia.togglePanel("jon4hz/trains:panel")
end
