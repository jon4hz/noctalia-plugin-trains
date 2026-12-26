--!nonstrict
-- Trains panel: the details behind the bar widget as a few cards in the
-- shell's palette.

local T = require("./lib/trains.luau")
local tr = noctalia.tr

local NAMES = { ice = "ICE", tgv = "TGV Lyria", eurostar = "Eurostar", demo = "Demo" }
local MORE_STOPS = 5 -- stops listed after the next one until expanded

local state = noctalia.state.get("train")
local expanded = false
local toggleStops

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
  local last = train.stops and T.lastStop(train.stops)
  if last then
    subtitle ..= ` · → {train.stops[last].name}`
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

-- Makes the stop the destination, or the last stop again if it already is.
local function choose(train, index)
  local chosen = train.chosen and train.destination == index
  noctalia.state.set("destination", chosen and {} or { train = train.train, stop = train.stops[index].name })
end

local function destinationCard(train)
  local stop = train.stops[train.destination]
  local children = {
    title("flag", tr("label.destination")),
    ui.row({ gap = 8, align = "end" }, {
      ui.label({ text = stop.name, fontSize = 18, fontWeight = "bold", flexGrow = 1, maxLines = 1 }),
      ui.label({
        text = stop.cancelled and tr("stop.cancelled") or T.arrival(stop),
        fontSize = 18,
        fontWeight = "bold",
        color = (stop.cancelled or stop.delay > 0) and "error" or "primary",
      }),
    }),
  }
  if stop.arrival and not stop.cancelled then
    local left = tr("panel.time_left", { time = T.duration(stop.arrival - os.time()) })
    table.insert(children, muted(stop.track and `{left} · {T.track(stop)}` or left))
  end
  if train.progress then
    table.insert(children, ui.row({ gap = 8, align = "center" }, {
      ui.progress({ progress = train.progress, fill = "primary", track = "on_surface/0.14", radius = 3, height = 6, flexGrow = 1 }),
      muted(tr("panel.progress", { percent = tostring(math.round(train.progress * 100)) }), { fontSize = 12 }),
    }))
  end
  if not train.chosen then
    table.insert(children, muted(tr("panel.choose"), { fontSize = 12, maxLines = 2 }))
  end
  return card({ key = "destination", gap = 6 }, children)
end

local function stopRow(train, index)
  local stop = train.stops[index]
  local chosen = train.chosen and train.destination == index
  local name = stop.additional and `{stop.name} ({tr("stop.additional")})` or stop.name
  local children = {
    ui.label({
      text = name,
      flexGrow = 1,
      maxLines = 1,
      color = chosen and "primary" or stop.cancelled and "on_surface_variant" or "on_surface",
    }),
  }
  if stop.oldTrack and not stop.cancelled then
    table.insert(children, ui.label({ text = T.track(stop), color = "error", fontSize = 12 }))
  end
  table.insert(children, ui.label({
    text = stop.cancelled and tr("stop.cancelled") or T.arrival(stop),
    color = (stop.cancelled or stop.delay > 0) and "error" or "on_surface_variant",
  }))
  local props = { key = `stop-{index}`, gap = 8, align = "center" }
  if chosen or not stop.cancelled then
    props.tooltip = tr(chosen and "panel.unset_destination" or "panel.set_destination")
    props.onClick = function()
      choose(train, index)
    end
  end
  return ui.row(props, children)
end

local function stopsCard(train)
  local stops = train.stops
  local nextStop = stops[train.next]
  local when = T.arrival(nextStop)
  local track = T.track(nextStop)
  local chosen = train.chosen and train.destination == train.next
  local children = {
    title("route", tr(nextStop.here and "label.now_at" or "label.next_stop")),
    ui.row({
      key = "next",
      tooltip = tr(chosen and "panel.unset_destination" or "panel.set_destination"),
      onClick = function()
        choose(train, train.next)
      end,
    }, {
      ui.label({
        text = nextStop.name,
        fontSize = 18,
        fontWeight = "bold",
        flexGrow = 1,
        maxLines = 1,
        color = chosen and "primary" or "on_surface",
      }),
    }),
    ui.label({
      text = track and `{when} · {track}` or when,
      color = (nextStop.delay > 0 or nextStop.oldTrack) and "error" or "on_surface_variant",
    }),
  }
  for _, notice in nextStop.notices or {} do
    table.insert(children, ui.label({ text = notice, color = "error", fontSize = 12, maxLines = 4 }))
  end
  local last = expanded and #stops or math.min(#stops, train.next + MORE_STOPS)
  if last > train.next then
    table.insert(children, ui.separator({ spacing = 4 }))
  end
  local rows = {}
  for index = train.next + 1, last do
    table.insert(rows, stopRow(train, index))
  end
  if #rows > MORE_STOPS then
    table.insert(children, ui.scroll({ key = "all-stops", gap = 6, height = 200 }, rows))
  else
    for _, item in rows do
      table.insert(children, item)
    end
  end
  local hidden = #stops - train.next - MORE_STOPS
  if hidden > 0 then
    local text = expanded and tr("stop.less") or tr("stop.more", { count = tostring(hidden) })
    table.insert(children, ui.row({
      key = "toggle-stops",
      onClick = function()
        toggleStops()
      end,
    }, { muted(text, { fontSize = 12 }) }))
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
    if train.destination then
      table.insert(children, destinationCard(train))
    end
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

function toggleStops()
  expanded = not expanded
  render()
end

noctalia.state.watch("train", function(value)
  state = value
  render()
end)

function onOpen(_context)
  state = noctalia.state.get("train")
  render()
end
