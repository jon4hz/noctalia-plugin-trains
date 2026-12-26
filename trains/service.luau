--!nonstrict
-- Trains service - the headless [[service]] entry. It watches NetworkManager
-- for the active WiFi and, while that is a known and enabled train, asks the
-- on-board portal for the train's data every refresh interval. Published as
-- the `train` state key:
--
--   {}                       not on a train (the `demo` setting fakes one)
--   { type, error = true }   on a train, the portal keeps failing
--   { type, train, speed, lat?, lon?, info, stops?, next?, destination?,
--     chosen?, restaurant?, menu?, data?, history, max, stale? }
--
-- speed, history and max are km/h, next and destination are indexes of stops,
-- chosen tells whether the user picked the destination and stale marks the
-- last good data while the portal is failing. See lib/trains.luau for the
-- rest.
--
-- menu is { total, available, soldOut = { name } } of the on-board restaurant.
--
-- The panel sets the `destination` state key to { train, stop } (names), or
-- {} to go back to the last stop. A chosen destination gets notifications.
--
-- IPC: noctalia msg plugin jon4hz/trains:service all refresh

local T = require("./lib/trains.luau")
local tr = noctalia.tr

-- Same headers as a browser on the portal page; the portals may want them.
local HEADERS = {
  "User-Agent: Mozilla/5.0 (X11; Linux x86_64) AppleWebKit/537.36",
  "Accept: application/json, text/plain, */*",
  "Accept-Language: en-US,en;q=0.9",
}

-- extra lists alternatives, the first one with a usable answer wins.
local SOURCES = {
  ice = {
    url = "https://iceportal.de/api1/rs/status",
    parse = T.ice,
    stationsUrl = "https://iceportal.de/api1/rs/pois/map/%d/%d/%d/%d",
    menuUrl = "https://iceportal.de/bap/api/products",
    parseMenu = T.iceMenu,
    -- Portals have either the new or the old trip endpoint.
    extra = {
      { url = "https://iceportal.de/api1/rs/trip", parse = T.iceTrip },
      { url = "https://iceportal.de/api1/rs/tripInfo/trip", parse = T.iceTripInfo },
    },
  },
  tgv = {
    url = "https://wifi.tgv-lyria.com/api/train/gps/position/",
    parse = T.tgv,
    extra = { { url = "https://wifi.tgv-lyria.com/api/travel/", parse = T.tgvTrip } },
  },
  eurostar = {
    url = "https://www.ombord.info/api/jsonp/position/",
    parse = T.eurostar,
    extra = { { url = "https://www.ombord.info/api/jsonp/user/", parse = T.eurostarUser } },
    decode = T.jsonp,
  },
}

-- --rescan no: only read what NetworkManager already knows, never scan.
local NMCLI = { "nmcli", "-t", "-f", "active,ssid", "device", "wifi", "list", "--rescan", "no" }

local EXTRA_EVERY = 6 -- refreshes between two fetches of the stops / data allowance
local MENU_EVERY = 300 -- seconds between two fetches of the restaurant's menu
local STATIONS_FILE = "stations.json" -- in the plugin's data directory
local STATIONS_AGE = 30 * 86400 -- seconds before the stations are fetched again
local STATIONS_RETRY = 300
local SOUTH, NORTH, WEST, EAST = 46, 56, 2, 18 -- where ICEs go
local MAX_FAILURES = 3 -- failed refreshes in a row before the last good data is dropped
local HISTORY = 120 -- speed samples kept for the panel's graph
local DELAY_STEP = 5 -- minutes the delay has to grow for another notification
local IDLE_INTERVAL = 60000 -- WiFi check off the train, should `nmcli monitor` have died

-- Everything known about the current stay on a train WiFi, nil off the train.
local conn = nil
local detecting = false
local detectAgain = false
-- What was last said about the chosen destination. Not part of conn, so losing
-- the WiFi for a moment does not repeat notifications.
local watched = nil
-- The stations of the ICE portal, kept in STATIONS_FILE between trains.
local stations = nil
local stationsAt = 0 -- not asked for again before

local function publish(state)
  noctalia.state.set("train", state)
end

-- cb(decoded table) or cb(nil) on any failure.
local function get(url, cb, decode)
  local accepted = noctalia.http({ url = url, headers = HEADERS }, function(res)
    local data = res.status == 200 and noctalia.json.decode(decode and decode(res.body) or res.body)
    cb(type(data) == "table" and data or nil)
  end)
  if not accepted then
    cb(nil)
  end
end

-- A portal answering something unexpected must not take the service down.
local function parse(parser, body)
  local ok, result = pcall(parser, body)
  if not ok then
    noctalia.log(`unexpected portal response: {result}`)
    return nil
  end
  return result
end

-- cb(result) of the first extra source that works, cb(nil) when none does.
local function getExtra(source, cb, index)
  index = index or 1
  local extra = source.extra[index]
  if not extra then
    return cb(nil)
  end
  get(extra.url, function(body)
    local result = body and parse(extra.parse, body)
    if result then
      cb(result)
    else
      getExtra(source, cb, index + 1)
    end
  end, source.decode)
end

local function checkLowData(c, data)
  local threshold = noctalia.getConfig("low_data_threshold")
  if data.remaining <= threshold and not c.lowDataNotified then
    c.lowDataNotified = true
    noctalia.notify(
      tr("notify.low_data.title"),
      tr("notify.low_data.body", {
        remaining = string.format("%.1f", data.remaining),
        used = T.megabytes(data.used),
        total = T.megabytes(data.total),
      })
    )
  elseif data.remaining > threshold + 5 then
    c.lowDataNotified = false
  end
end

-- Notifies about changes at the chosen destination and shortly before it.
local function checkDestination(data)
  if not data.chosen then
    return
  end
  local stop = data.stops[data.destination]
  local key = `{data.train}/{stop.name}`
  local left = stop.arrival and stop.arrival - os.time()
  local soon = left ~= nil and left <= noctalia.getConfig("arrival_notice") * 60
  if not watched or watched.key ~= key then
    watched = { key = key, delay = stop.delay, track = stop.track, cancelled = stop.cancelled, soon = soon }
    return
  end

  local function notify(kind, body)
    noctalia.notify(tr(`notify.{kind}.title`), body)
  end
  if stop.cancelled then
    if not watched.cancelled then
      notify("cancelled", tr("notify.cancelled.body", { stop = stop.name }))
    end
    watched.cancelled = true
    return
  end
  watched.cancelled = false
  if stop.track and watched.track and stop.track ~= watched.track then
    notify("track", `{stop.name} · {T.track(stop)}`)
  end
  watched.track = stop.track or watched.track
  if stop.delay >= watched.delay + DELAY_STEP then
    notify("delay", `{stop.name} · {T.arrival(stop)}`)
    watched.delay = stop.delay
  end
  watched.delay = math.min(watched.delay, stop.delay)
  if soon and not watched.soon and noctalia.getConfig("arrival_notice") > 0 then
    watched.soon = true
    local body = tr("notify.arriving.body", { stop = stop.name, time = T.duration(left) })
    notify("arriving", stop.track and `{body} · {T.track(stop)}` or body)
  end
end

local function setDestination(data)
  data.destination, data.chosen = T.destination(data.stops, data.next, data.train, noctalia.state.get("destination"))
end

-- The menu is big and changes slowly, so it is fetched on its own schedule.
-- What is sold out is only known while the restaurant takes orders.
local function fetchMenu(c)
  local source = SOURCES[c.kind]
  local open = c.last.restaurant == "ACTIVE" or c.last.restaurant == "PAUSED"
  if not open or not source or not source.menuUrl or os.time() < c.menuAt then
    return
  end
  c.menuAt = os.time() + MENU_EVERY
  get(source.menuUrl, function(body)
    c.menu = body and parse(source.parseMenu, body) or nil
    if c == conn and c.last then
      c.last.menu = c.menu
      publish(c.last)
    end
  end)
end

local function useStations(found)
  stations = found
  local data = conn and conn.last
  if data and data.stops then
    T.locate(data.stops, stations)
    publish(data)
  end
end

-- Once per STATIONS_AGE. All of them at once are too much for one callback, so
-- they are fetched one degree of latitude after the other.
local function fetchStations(c)
  local source = SOURCES[c.kind]
  if stations or not source or not source.stationsUrl or not c.last.stops or os.time() < stationsAt then
    return
  end
  stationsAt = os.time() + STATIONS_RETRY
  local dir = noctalia.pluginDataDir()
  local path = dir and `{dir}/{STATIONS_FILE}`
  local cached = path and noctalia.readFile(path)
  cached = cached and noctalia.json.decode(cached)
  if type(cached) == "table" and cached.at and os.time() - cached.at < STATIONS_AGE then
    return useStations(cached.stations)
  end

  local found = {}
  local function slice(south)
    if c ~= conn then
      return
    elseif south >= NORTH then
      if path then
        noctalia.writeFile(path, noctalia.json.encode({ at = os.time(), stations = found }) or "")
      end
      return useStations(found)
    end
    get(string.format(source.stationsUrl, south, WEST, south + 1, EAST), function(body)
      local part = body and parse(T.iceStations, body)
      if part then
        table.move(part, 1, #part, #found + 1, found)
        slice(south + 1)
      end
    end)
  end
  slice(SOUTH)
end

local detect

local function fetch()
  local c = conn
  if not c or c.busy then
    return
  end
  c.busy = true
  local source = SOURCES[c.kind]
  local wantExtra = c.ticks % EXTRA_EVERY == 0
  c.ticks += 1

  local function done(data, extra)
    c.busy = false
    if c ~= conn then
      return -- left the train while the request was on its way
    end
    if not data then
      c.failures += 1
      c.ticks = 0 -- fetch the stops again with the next good answer
      if c.last and c.failures < MAX_FAILURES then
        c.last.stale = true
        publish(c.last)
      else
        c.last = nil
        publish({ type = c.kind, error = true })
      end
      return detect() -- maybe the WiFi is gone
    end
    c.failures = 0
    if wantExtra and not extra then
      c.ticks = 0 -- try again on the next refresh
    end
    if extra and extra.stops then
      T.locate(extra.stops, stations or {})
    end
    c.extra = extra or c.extra
    for key, value in c.extra do
      data[key] = value
    end
    data.type = c.kind
    data.next = T.nextStop(data.stops, os.time())
    setDestination(data)
    checkDestination(data)
    table.insert(c.history, data.speed)
    if #c.history > HISTORY then
      table.remove(c.history, 1)
    end
    c.max = math.max(c.max, data.speed)
    data.history, data.max = c.history, c.max
    if data.data then
      checkLowData(c, data.data)
    end
    if data.restaurant ~= "INACTIVE" then
      data.menu = data.menu or c.menu
    end
    c.last = data
    publish(data)
    fetchMenu(c)
    fetchStations(c)
  end

  if c.kind == "demo" then
    return done(T.demo(c.ticks), wantExtra and T.demoTrip(os.time()) or nil)
  end
  get(source.url, function(body)
    local data = body and parse(source.parse, body)
    if not data or not wantExtra then
      return done(data)
    end
    getExtra(source, function(extra)
      done(data, extra)
    end)
  end, source.decode)
end

local function applyInterval()
  noctalia.setUpdateInterval(conn and noctalia.getConfig("refresh_interval") * 1000 or IDLE_INTERVAL)
end

function detect()
  if detecting then
    detectAgain = true
    return
  end
  detecting = true
  local accepted = noctalia.runAsync(NMCLI, function(res)
    detecting = false
    local kind = res.exitCode == 0 and T.detect(res.stdout) or nil
    if kind and not noctalia.getConfig(`{kind}_enabled`) then
      kind = nil
    end
    if noctalia.getConfig("demo") then
      kind = "demo"
    end
    if kind ~= (conn and conn.kind) then
      conn = kind and { kind = kind, extra = {}, failures = 0, history = {}, max = 0, ticks = 0, menuAt = 0 } or nil
      applyInterval()
      if conn then
        fetch()
      else
        publish({})
      end
    end
    if detectAgain then
      detectAgain = false
      detect()
    end
  end)
  if not accepted then
    detecting = false
  end
end

function update()
  if conn then
    fetch()
  else
    detect()
  end
end

-- Defined so a settings change is applied without restarting the service.
function onConfigChanged()
  applyInterval()
  detect()
end

function onResume()
  detect()
end

function onIpc(event)
  if event == "refresh" then
    update()
  end
end

noctalia.state.watch("destination", function()
  watched = nil
  local data = conn and conn.last
  if data then
    setDestination(data)
    checkDestination(data)
    publish(data)
  end
end)

publish({})
applyInterval()
-- One line per network change, so joining or leaving a train is noticed
-- without polling.
noctalia.runStream("nmcli monitor", function(_line)
  detect()
end)
detect()
