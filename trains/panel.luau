--!nonstrict
-- Trains panel: the details behind the bar widget as a few cards in the
-- shell's palette.

local T = require("./lib/trains.luau")
local BORDERS = require("./lib/borders.luau")
local tr = noctalia.tr

local NAMES = { ice = "ICE", tgv = "TGV Lyria", eurostar = "Eurostar", demo = "Demo" }
local MORE_STOPS = 6 -- stops listed after the next one until expanded

local state = noctalia.state.get("train")
local expanded = false
local map = {} -- svg, path and the previous path of the drawn map
local COLUMN = 364
local MAP_WIDTH, MAP_HEIGHT = 340, 300
local LIVE_MAP_URL = "https://iceportal.de/Karte_neu"
local MENU_URL = "https://iceportal.de/speisekarte"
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

-- Images are cached by path, so every new map gets a new file.
local function mapCard(train)
  local svg = T.mapSvg(train, {
    accent = noctalia.getColor("primary"),
    border = noctalia.getColor("outline_variant"),
    line = noctalia.getColor("on_surface_variant"),
    text = noctalia.getColor("on_surface"),
    muted = noctalia.getColor("on_surface_variant"),
    font = noctalia.getSetting("shell.font_family"),
  }, MAP_WIDTH, MAP_HEIGHT, BORDERS)
  local dir = noctalia.pluginDataDir()
  if not svg or not dir then
    return nil
  end
  if svg ~= map.svg then
    local path = `{dir}/map-{noctalia.nowMs()}.svg`
    if not noctalia.writeFile(path, svg) then
      return nil
    end
    if map.old then
      noctalia.removeFile(map.old)
    end
    map = { svg = svg, path = path, old = map.path }
  end
  return card({ key = "map" }, {
    ui.image({
      key = "map-image",
      path = map.path,
      width = MAP_WIDTH,
      height = MAP_HEIGHT,
      fit = "contain",
      tooltip = tr("panel.open_live_map"),
      onClick = function()
        noctalia.runAsync({ "xdg-open", LIVE_MAP_URL })
        panel.close()
      end,
    }),
  })
end

-- Name and arrival of a stop in big, how long until then and the platform.
local function stopHead(stop, props, color)
  local bad = stop.cancelled or stop.delay > 0
  local left = stop.arrival and not stop.here and not stop.cancelled
    and tr("panel.time_left", { time = T.duration(stop.arrival - os.time()) })
  local track = T.track(stop)
  local details = left and track and `{left} · {track}` or left or track
  props.gap = 8
  props.align = "end"
  local children = {
    ui.row(props, {
      ui.label({ text = stop.name, fontSize = 18, fontWeight = "bold", flexGrow = 1, maxLines = 1, color = color }),
      ui.label({
        text = stop.cancelled and tr("stop.cancelled") or T.arrival(stop),
        fontSize = 18,
        fontWeight = "bold",
        color = bad and "error" or "primary",
      }),
    }),
  }
  if details then
    table.insert(children, ui.label({ text = details, color = stop.oldTrack and "error" or "on_surface_variant" }))
  end
  return children
end

local function destinationCard(train)
  local children = stopHead(train.stops[train.destination], { key = "destination-stop" })
  table.insert(children, 1, title("flag", tr("label.destination")))
  return card({ key = "destination", gap = 6 }, children)
end

-- What makes a stop clickable.
local function choosable(train, index, props)
  local chosen = train.chosen and train.destination == index
  if chosen or not train.stops[index].cancelled then
    props.tooltip = tr(chosen and "panel.unset_destination" or "panel.set_destination")
    props.onClick = function()
      choose(train, index)
    end
  end
  return props
end

local function stopRow(train, index)
  local stop = train.stops[index]
  local chosen = train.chosen and train.destination == index
  local children = {
    ui.glyph({
      name = chosen and "flag" or "circle",
      size = chosen and 14 or 10,
      width = 14,
      color = chosen and "primary" or stop.cancelled and "error" or "outline_variant",
    }),
    ui.label({
      text = stop.additional and `{stop.name} ({tr("stop.additional")})` or stop.name,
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
  return ui.row(choosable(train, index, { key = `stop-{index}`, gap = 8, align = "center" }), children)
end

local function stopsCard(train)
  local stops = train.stops
  local nextStop = stops[train.next]
  local chosen = train.chosen and train.destination == train.next
  local children = stopHead(nextStop, choosable(train, train.next, { key = "next" }), chosen and "primary" or nil)
  table.insert(children, 1, title("route", tr(nextStop.here and "label.now_at" or "label.next_stop")))
  for _, notice in nextStop.notices or {} do
    table.insert(children, ui.label({ text = notice, color = "error", fontSize = 12, maxLines = 4 }))
  end
  local last = expanded and #stops or math.min(#stops, train.next + MORE_STOPS)
  if last > train.next then
    table.insert(children, ui.separator({ spacing = 4 }))
  end
  for index = train.next + 1, last do
    table.insert(children, stopRow(train, index))
  end
  local hidden = #stops - train.next - MORE_STOPS
  if hidden > 0 then
    table.insert(children, ui.row({
      key = "toggle-stops",
      gap = 8,
      align = "center",
      onClick = function()
        toggleStops()
      end,
    }, {
      ui.glyph({ name = expanded and "chevron-up" or "chevron-down", size = 14, width = 14, color = "on_surface_variant" }),
      muted(expanded and tr("stop.less") or tr("stop.more", { count = tostring(hidden) }), { fontSize = 12 }),
    }))
  end
  return card({ key = "stops", gap = 6 }, children)
end

local function restaurantCard(train)
  local heading = title("tools-kitchen-2", tr(`restaurant.{train.restaurant}`))
  table.insert(heading.children, ui.spacer({ flexGrow = 1 }))
  table.insert(heading.children, ui.button({
    key = "menu",
    glyph = "external-link",
    variant = "ghost",
    controlSize = "sm",
    tooltip = tr(train.restaurant == "ACTIVE" and "restaurant.order" or "restaurant.menu"),
    onClick = function()
      noctalia.runAsync({ "xdg-open", MENU_URL })
      panel.close()
    end,
  }))
  local children = { heading }
  if train.menu and #train.menu.soldOut > 0 then
    local items = table.concat(train.menu.soldOut, ", ")
    table.insert(children, muted(tr("restaurant.sold_out", { items = items }), { fontSize = 12, maxLines = 3 }))
  end
  return card({ key = "restaurant", gap = 2 }, children)
end

-- Two facts per row, the label above the value.
local function infoCard(info)
  local rows = {}
  for index = 1, #info, 2 do
    local cells = {}
    for _, item in { info[index], info[index + 1] } do
      table.insert(cells, ui.column({ key = item[1], gap = 0, width = (COLUMN - 34) / 2 }, {
        muted(item[1], { fontSize = 11 }),
        ui.label({ text = item[2], maxLines = 1 }),
      }))
    end
    table.insert(rows, ui.row({ key = `info-{index}`, gap = 10 }, cells))
  end
  return card({ key = "info", gap = 8 }, rows)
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
  local children = {}
  if not train.type then
    table.insert(children, notice("idle", "wifi-off", tr("panel.idle"), "on_surface_variant"))
  elseif not train.speed then
    table.insert(children, notice("error", "alert-triangle", tr("error.fetch"), "error"))
  else
    if train.stale then
      table.insert(children, notice("stale", "wifi-off", tr("panel.stale"), "on_surface_variant"))
    end
    local left, right = { speedCard(train) }, {}
    if train.next then
      table.insert(left, stopsCard(train))
      table.insert(left, destinationCard(train))
      table.insert(right, mapCard(train))
    end
    if train.restaurant then
      table.insert(right, restaurantCard(train))
    end
    if #train.info > 0 then
      table.insert(right, infoCard(train.info))
    end
    if train.data then
      table.insert(right, dataCard(train.data))
    end
    table.insert(children, ui.row({ key = "columns", gap = 10, align = "start" }, {
      ui.column({ key = "left", gap = 10, width = COLUMN }, left),
      ui.column({ key = "right", gap = 10, width = COLUMN }, right),
    }))
  end
  -- The header stays, the cards scroll once they are higher than the panel.
  panel.render(ui.column({ gap = 10, flexGrow = 1 }, {
    header(train),
    ui.scroll({ key = "cards", gap = 10, flexGrow = 1 }, children),
  }))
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
  -- Maps left over from before.
  local dir = noctalia.pluginDataDir()
  for _, name in dir and noctalia.listDir(dir) or {} do
    if string.match(name, "^map%-%d+%.svg$") then
      noctalia.removeFile(`{dir}/{name}`)
    end
  end
  map = {}
  state = noctalia.state.get("train")
  render()
end
