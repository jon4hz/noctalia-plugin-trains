--!nonstrict
-- Trains bar widget: the train's speed, its next stop or the ETA at the
-- destination. Hidden unless the
-- active WiFi is a known and enabled train. Click opens the panel.

local T = require("./lib/trains.luau")
local tr = noctalia.tr

local state = noctalia.state.get("train")

local function render()
  local train = state or {}
  barWidget.setVisible(train.type ~= nil)
  barWidget.setGlyph("train")
  -- "on_surface" keeps the colours the user configured for the widget.
  local color = train.error and "error" or train.stale and "on_surface_variant" or "on_surface"
  barWidget.setColor(color)
  barWidget.setGlyphColor(color)
  if not train.speed then
    barWidget.setText(train.error and tr("widget.error") or "--")
    barWidget.setTooltip(train.error and tr("error.fetch") or nil)
    return
  end

  local unit = noctalia.getConfig("unit")
  local stop = train.next and train.stops[train.next]
  local text = tostring(T.speed(train.speed, unit))
  if not barWidget.isVertical() then
    text ..= " " .. tr(`unit.{unit}`)
  end
  local destination = train.destination and train.stops[train.destination]
  local display = noctalia.getConfig("display")
  if stop and (display == "next_stop" or display == "speed_next_stop") then
    local where = stop.here and tr("stop.now_at", { stop = stop.name }) or `{stop.name} {T.arrival(stop)}`
    text = display == "next_stop" and where or `{text} · {where}`
  elseif destination and display == "destination" then
    text = `{destination.name} {T.eta(destination, os.time())}`
  end
  barWidget.setText(text)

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
