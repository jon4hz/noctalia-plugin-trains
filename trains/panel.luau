--!nonstrict
-- Trains panel: the details behind the bar widget as a few cards in the
-- shell's palette.

local T = require("./lib/trains.luau")
local tr = noctalia.tr

local NAMES = { ice = "ICE", tgv = "TGV Lyria", eurostar = "Eurostar", demo = "Demo" }
local MORE_STOPS = 5 -- stops listed after the next one

local state = noctalia.state.get("train")

local function muted(text, props)
  props = props or {}
  props.text = text
  props.color = "on_surface_variant"
  return ui.label(props)
end

local function card(props, children)
  props.padding = 12
  props.radius = 12
  props.fill = "surface_container/0.5"
  return ui.column(props, children)
end

local function title(glyph, text)
  return ui.row({ gap = 6, align = "center" }, {
    ui.glyph({ name = glyph, size = 16, color = "primary" }),
    muted(text),
  })
end

local function notice(key, glyph, text, color)
  return card({ key = key }, {
    ui.row({ align = "center", gap = 8 }, {
      ui.glyph({ name = glyph, size = 18, color = color }),
      ui.label({ text = text, color = color, flexGrow = 1, maxLines = 2 }),
    }),
  })
end

local function header(train)
  local subtitle = train.type and tr("panel.wifi", { name = NAMES[train.type] }) or tr("panel.not_on_train")
  local last = train.stops and train.stops[#train.stops]
  if last then
    subtitle ..= ` · → {last.name}`
  end
  return ui.row({ align = "center", gap = 10 }, {
    ui.glyph({ name = "train", size = 22, color = "primary" }),
    ui.column({ gap = 2, flexGrow = 1 }, {
      ui.label({ text = train.train or NAMES[train.type] or "Trains", fontSize = 16, fontWeight = "bold" }),
      muted(subtitle, { fontSize = 12, maxLines = 1 }),
    }),
    ui.button({
      glyph = "settings",
      variant = "ghost",
      tooltip = tr("panel.settings"),
      onClick = function()
        noctalia.openSettings()
      end,
    }),
  })
end

local function speedCard(train)
  local unit = noctalia.getConfig("unit")
  local unitName = tr(`unit.{unit}`)
  local children = {
    title("gauge", tr("label.speed")),
    ui.row({ gap = 6, align = "end" }, {
      ui.label({ text = tostring(T.speed(train.speed, unit)), fontSize = 40, fontWeight = "bold", color = "primary" }),
      muted(unitName, { fontSize = 16 }),
      ui.spacer({ flexGrow = 1 }),
      muted(tr("panel.max_speed", { speed = tostring(T.speed(train.max, unit)), unit = unitName })),
    }),
  }
  if #train.history > 1 then
    local values = {}
    for index, speed in train.history do
      values[index] = speed / math.max(train.max, 1)
    end
    table.insert(children, ui.graph({ values = values, color = "primary", fillOpacity = 0.2, height = 48 }))
  end
  if train.lat and train.lon then
    table.insert(children, ui.row({
      gap = 6,
      align = "center",
      tooltip = tr("panel.open_map"),
      onClick = function()
        local at = string.format("%.5f/%.5f", train.lat, train.lon)
        noctalia.runAsync({
          "xdg-open",
          string.format("https://www.openstreetmap.org/?mlat=%.5f&mlon=%.5f#map=12/%s", train.lat, train.lon, at),
        })
        panel.close()
      end,
    }, {
      ui.glyph({ name = "map-pin", size = 14, color = "on_surface_variant" }),
      muted(T.coordinates(train.lat, train.lon)),
    }))
  end
  return card({ key = "speed", gap = 6 }, children)
end

local function stopsCard(train)
  local stops = train.stops
  local nextStop = stops[train.next]
  local late = nextStop.delay > 0
  local when = T.arrival(nextStop)
  if nextStop.track then
    when ..= " · " .. tr("stop.track", { track = nextStop.track })
  end
  local children = {
    title("route", tr("label.next_stop")),
    ui.label({ text = nextStop.name, fontSize = 18, fontWeight = "bold", maxLines = 1 }),
    ui.label({ text = when, color = late and "error" or "on_surface_variant" }),
  }
  local last = math.min(#stops, train.next + MORE_STOPS)
  if last > train.next then
    table.insert(children, ui.separator({ spacing = 4 }))
  end
  for index = train.next + 1, last do
    local stop = stops[index]
    table.insert(children, ui.row({ key = `stop-{index}`, gap = 8 }, {
      ui.label({ text = stop.name, flexGrow = 1, maxLines = 1 }),
      ui.label({ text = T.arrival(stop), color = stop.delay > 0 and "error" or "on_surface_variant" }),
    }))
  end
  if last < #stops then
    table.insert(children, muted(tr("stop.more", { count = tostring(#stops - last) }), { fontSize = 12 }))
  end
  return card({ key = "stops", gap = 6 }, children)
end

local function infoCard(info)
  local rows = {}
  for _, item in info do
    table.insert(rows, ui.row({ key = item[1], gap = 8 }, {
      muted(item[1], { width = 96 }),
      ui.label({ text = item[2], flexGrow = 1, maxLines = 2 }),
    }))
  end
  return card({ key = "info", gap = 6 }, rows)
end

local function dataCard(data)
  local color = data.remaining <= noctalia.getConfig("low_data_threshold") and "error" or "primary"
  return card({ key = "data", gap = 8 }, {
    title("wifi", tr("label.data")),
    ui.row({ gap = 12, align = "center" }, {
      ui.ring({ progress = math.clamp(data.used / data.total, 0, 1), fill = color, thickness = 5, width = 44, height = 44 }),
      ui.column({ gap = 2, flexGrow = 1 }, {
        ui.label({
          text = tr("data.left", { percent = string.format("%.1f", data.remaining) }),
          fontWeight = "bold",
          color = color == "error" and "error" or "on_surface",
        }),
        muted(tr("data.used", { used = T.megabytes(data.used), total = T.megabytes(data.total) })),
      }),
    }),
  })
end

local function render()
  local train = state or {}
  local children = { header(train) }
  if not train.type then
    table.insert(children, notice("idle", "wifi-off", tr("panel.idle"), "on_surface_variant"))
  elseif not train.speed then
    table.insert(children, notice("error", "alert-triangle", tr("error.fetch"), "error"))
  else
    if train.stale then
      table.insert(children, notice("stale", "wifi-off", tr("panel.stale"), "on_surface_variant"))
    end
    table.insert(children, speedCard(train))
    if train.next then
      table.insert(children, stopsCard(train))
    end
    if #train.info > 0 then
      table.insert(children, infoCard(train.info))
    end
    if train.data then
      table.insert(children, dataCard(train.data))
    end
  end
  panel.render(ui.column({ gap = 10 }, children))
end

noctalia.state.watch("train", function(value)
  state = value
  render()
end)

function onOpen(_context)
  state = noctalia.state.get("train")
  render()
end
