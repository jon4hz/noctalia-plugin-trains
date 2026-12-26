-- Scenarios for lib/trains.luau and service.luau, appended to both by
-- tests/run.sh so `T`, `host` and the service callbacks are in scope.

local function eq(actual, expected, what)
  if actual ~= expected then
    error(`{what}: expected {tostring(expected)}, got {tostring(actual)}`, 2)
  end
end

local function info(train, label)
  for _, item in train.info do
    if item[1] == label then
      return item[2]
    end
  end
  return nil
end

local ICE_STATUS = "https://iceportal.de/api1/rs/status"
local ICE_TRIP = "https://iceportal.de/api1/rs/tripInfo/trip"
local TGV_GPS = "https://wifi.tgv-lyria.com/api/train/gps/position/"
local TGV_TRAVEL = "https://wifi.tgv-lyria.com/api/travel/"

---- library

eq(T.detect("no:WIFIonICE\nyes:_WIFI_LYRIA\n"), "tgv", "active ssid wins")
eq(T.detect("no:WIFIonICE\nyes:Home\n"), nil, "unknown wifi")
eq(T.detect(""), nil, "no wifi")
eq(T.jsonp(' ({"a":"1"});\n'), '{"a":"1"}', "jsonp is unwrapped")
eq(T.megabytes(1500000), "1.50", "megabytes")
eq(T.speed(249.6, "kmh"), 250, "km/h")
eq(T.speed(160.9344, "mph"), 100, "mph")
eq(T.coordinates(50.1, -8.25), "50.1000°N, 8.2500°W", "coordinates")
eq(T.isoTime("1970-01-02T00:00:00Z"), 86400, "iso time in UTC")
eq(T.isoTime("1970-01-02T01:00:00.000+01:00"), 86400, "iso time with an offset")
eq(T.isoTime("1970-01-01T23:00-0100"), 86400, "iso time west of UTC")
eq(T.isoTime(nil), nil, "no iso time")
eq(T.nextStop({ { departure = 10 }, { arrival = 30 } }, 20), 2, "next stop by time")
eq(T.nextStop({ { passed = true, departure = 99 }, { passed = false, arrival = 1 } }, 20), 2, "next stop by flag")
eq(T.nextStop({ { arrival = 10 } }, 20), nil, "no next stop at the end of the line")
eq(T.nextStop(nil, 20), nil, "no next stop without stops")

---- ICE trip, new endpoint

local function iceEvent(name, scheduled, actual, extra)
  local event = { eventType = "ARRIVAL", stationName = name, scheduledTime = scheduled, actualTime = actual, cancelled = false }
  for key, value in extra or {} do
    event[key] = value
  end
  return event
end

local iceTripBody = {
  displayValue = "ICE 200", vzn = "200", actualNextStop = 2,
  stops = {
    iceEvent("Basel SBB", "1970-01-02T00:00:00Z", "1970-01-02T00:00:00Z", { eventType = "DEPARTURE" }),
    iceEvent("Freiburg", "1970-01-02T01:00:00Z", nil, { cancelled = true }),
    iceEvent("Offenburg", "1970-01-02T02:00:00Z", "1970-01-02T02:05:00Z", { scheduledPlatform = "3", actualPlatform = "4" }),
    iceEvent("Karlsruhe", "1970-01-02T03:00:00Z", nil, { scheduledPlatform = "1" }),
  },
}
local iceTrip = T.iceTrip(iceTripBody)
eq(iceTrip.train, "ICE 200", "new ice trip train")
eq(#iceTrip.stops, 4, "cancelled stops are kept")
eq(iceTrip.stops[2].cancelled, true, "and marked")
eq(iceTrip.stops[1].departure, 86400, "new ice trip departure")
local iceNext = iceTrip.stops[T.nextStop(iceTrip.stops, 0)]
eq(iceNext.name, "Offenburg", "new ice trip next stop is zero-based and skips cancelled ones")
eq(iceNext.arrival, 86400 + 7500, "new ice trip arrival")
eq(iceNext.delay, 5, "new ice trip delay")
eq(iceNext.track, "4", "new ice trip actual track")
eq(iceNext.oldTrack, "3", "new ice trip changed track")
eq(iceNext.here, false, "not at the next stop yet")
eq(iceTrip.stops[4].track, "1", "new ice trip scheduled track")
eq(iceTrip.stops[4].oldTrack, nil, "track did not change")
iceTripBody.actualCurrentStop, iceTripBody.actualNextStop = 2, 3
iceTrip = T.iceTrip(iceTripBody)
eq(iceTrip.stops[T.nextStop(iceTrip.stops, 0)].name, "Offenburg", "the stop the train stands at is not passed")
eq(iceTrip.stops[3].here, true, "the train is at the stop")
iceTripBody.actualCurrentStop, iceTripBody.actualNextStop = nil, nil
iceTrip = T.iceTrip(iceTripBody)
eq(iceTrip.stops[T.nextStop(iceTrip.stops, 86400 + 8000)].name, "Karlsruhe", "new ice trip falls back to the time")

---- destination

eq(T.duration(301), "6 min", "started minutes count")
eq(T.duration(7500), "2 h 05 min", "hours")
eq(T.duration(-10), "0 min", "never negative")
local line = { { name = "A", passed = true }, { name = "B" }, { name = "C" }, { name = "D", cancelled = true } }
local function destination(choice)
  local index, chosen = T.destination(line, 2, "ICE 1", choice)
  return `{index} {chosen}`
end
eq(destination(nil), "3 false", "defaults to the last stop that is served")
eq(destination({ train = "ICE 1", stop = "B" }), "2 true", "chosen stop")
eq(destination({ train = "ICE 2", stop = "B" }), "3 false", "a choice is for one train")
eq(destination({ train = "ICE 1", stop = "A" }), "3 false", "a passed stop is no destination")
eq(destination({ train = "ICE 1", stop = "D" }), "4 true", "a cancelled choice is kept")
eq(T.destination(line, nil, "ICE 1", nil), nil, "no destination at the end of the line")

---- restaurant

eq(T.ice({ bapServiceStatus = "ACTIVE" }).restaurant, "ACTIVE", "taking orders")
eq(T.ice({ bapServiceStatus = "WHATEVER" }).restaurant, "INACTIVE", "unknown restaurant state")
eq(T.ice({}).restaurant, nil, "no restaurant state")
local function product(title, category, visible, available)
  return { title = title, category = category, status = { visible = visible, available = available } }
end
local products = {
  product("Croissant", "Snacks", true, true), product("Croissant", "Snacks", true, true),
  product("Mayo", "Snacks", true, false), product("Soup", "Snacks", false, false), product("Large", "", true, false),
}
local menu = T.iceMenu(products)
eq(menu.total, 2, "menu counts visible items once")
eq(menu.available, 1, "menu available items")
eq(table.concat(menu.soldOut, ","), "Mayo", "menu sold out items")

---- map

local function poi(category, href)
  return { category = { id = category }, navigation = { href = href }, position = { latitude = #href, longitude = 7 } }
end
local STATION_HREFS = {
  "/staedtejournal/hamburg/hamburg_altona_bahnhof", "/staedtejournal/hamburg/hamburg_hauptbahnhof",
  "/staedtejournal/koeln/koeln_messe_deutz_bahnhof", "/staedtejournal/koeln/koeln_hauptbahnhof",
  "/staedtejournal/frankfurt_am_main/frankfurt_flughafen_fernbahnhof", "/staedtejournal/basel/basel_sbb_bahnhof",
  "/staedtejournal/siegburg/siegburg_hauptbahnhof", "/staedtejournal/freiburg/freiburg_breisgau_hauptbahnhof",
}
local pois = { pois = { poi("poi-shopping", STATION_HREFS[2]), poi("poi-bahnhof", "/elsewhere") } }
for _, href in STATION_HREFS do
  table.insert(pois.pois, poi("poi-bahnhof", href))
end
local stationList = T.iceStations(pois)
eq(#stationList, #STATION_HREFS, "only stations with a usable link")
for name, href in {
  ["Hamburg-Altona"] = STATION_HREFS[1], ["Hamburg Hbf"] = STATION_HREFS[2], ["Köln Messe/Deutz"] = STATION_HREFS[3],
  ["Köln Hbf"] = STATION_HREFS[4], ["Frankfurt(M) Flughafen Fernbf"] = STATION_HREFS[5], ["Basel SBB"] = STATION_HREFS[6],
  ["Siegburg/Bonn"] = STATION_HREFS[7], ["Freiburg(Breisgau) Hbf"] = STATION_HREFS[8],
} do
  local found = { { name = name } }
  T.locate(found, stationList)
  eq(found[1].lat, #href, `position of {name}`)
end
local mapStops = { { name = "A & B", lat = 47.998, lon = 7.842 }, { name = "Köln Hbf", lat = 50.943, lon = 6.958 }, { name = "Basel Bad Bf" } }
T.locate(mapStops, stationList)
eq(mapStops[3].lat, nil, "unknown station")
mapStops[2].lat, mapStops[2].lon = 50.943, 6.958
local mapColors = { accent = "#000001", line = "#000002", text = "#000003", muted = "#000004", border = "#000005" }
local svg = T.mapSvg({ stops = mapStops, next = 2, destination = 2, lat = 49, lon = 7.5 }, mapColors, 300, 200)
eq(select(2, string.gsub(svg, "<circle", "")), 4, "a dot per known stop and the train")
eq(string.find(svg, "A &amp; B", 1, true) ~= nil, true, "names are escaped")
eq(string.find(svg, "<path", 1, true), nil, "no borders unless given")
svg = T.mapSvg({ stops = mapStops }, mapColors, 300, 200, { { 7, 48, 8, 49 }, { 6, 50, 7, 51 } })
eq(select(2, string.gsub(svg, "M%-?%d+ %-?%d+L", "")), 2, "a path per border")
eq(T.mapSvg({ stops = { mapStops[1], mapStops[3] } }, mapColors, 300, 200), nil, "no map without positions")
eq(T.mapSvg({}, mapColors, 300, 200), nil, "no map without stops")

---- bar text

eq(T.shortName("Frankfurt(M) Flughafen Fernbf"), "Frankfurt Flughafen", "short name")
eq(T.shortName("Münster(Westf)Hbf"), "Münster", "short name without spaces")
eq(T.shortName("Basel Bad Bf"), "Basel Bad Bf", "short name keeps the rest")
eq(T.shortDuration(6780), "1h53", "short hours")
eq(T.shortDuration(700), "12m", "short minutes")
local barTrain = { next = 1, destination = 2, stops = {
  { name = "Offenburg", arrival = 600, delay = 0 }, { name = "Köln Hbf", arrival = 7200, delay = 5 },
} }
local function bar(on)
  local options = {}
  for key in string.gmatch(on, "%S+") do
    options[`show_{key}`] = true
  end
  local out = {}
  for _, part in T.barParts(barTrain, "158", options, 0) do
    table.insert(out, (part.glyph and `<{part.glyph}>` or "") .. part.text)
  end
  return table.concat(out, "|")
end
eq(bar("speed name arrival"), "158", "bar speed")
eq(bar("next_stop name arrival"), "<map-pin>Offenburg 00:10", "bar next stop")
eq(bar("speed destination name arrival time_left"), "158|<flag>Köln 02:00 (+5)|2h00", "bar destination with everything")
eq(bar("speed next_stop destination name"), "158|<map-pin>Offenburg|<flag>Köln", "bar both stops")
eq(bar("speed destination time_left"), "158|<flag>2h00", "bar parts can be left out")
eq(bar("name arrival"), "158", "bar is never empty")
barTrain.destination = 1
eq(bar("next_stop destination name"), "<map-pin>Offenburg", "bar shows the same stop once")
barTrain.destination = 2
barTrain.stops[2].cancelled = true
eq(bar("speed destination arrival time_left"), "158|<flag>stop.cancelled", "bar cancelled destination")
barTrain.stops[1].here = true
eq(bar("next_stop name arrival time_left"), "<map-pin>stop.now_at", "bar at a stop")

---- service: not on a train

eq(host.interval, 60000, "idles off the train")
eq(next(host.state.train), nil, "empty state off the train")
eq(#host.requests, 0, "no portal request off the train")

---- ICE

host.ssid = "WIFIonICE"
host.monitor("wlan0: connected")
eq(host.interval, 5000, "ticks at the refresh interval on the train")
eq(host.state.train.type, "ice", "ice detected by the network monitor")
eq(host.state.train.error, true, "portal failure is reported")

host.routes[ICE_STATUS] = {
  connection = true, internet = "HIGH", gpsStatus = "VALID", latitude = 50.1, longitude = -8.25,
  series = "412", speed = 249.6, trainType = "ICE", tzn = "Tz9012", wagonClass = "SECOND",
}
update()
local train = host.state.train
eq(train.train, "ICE Tz9012", "ice train id without trip info")
eq(train.speed, 249.6, "ice speed is km/h")
eq(train.lat, 50.1, "latitude")
eq(info(train, "info.internet"), "internet.HIGH", "ice internet")
eq(train.next, nil, "no next stop without trip info")

-- A response the parser cannot handle is logged and skipped; the service
-- keeps going.
host.routes[ICE_TRIP] = { trip = { stops = 5 } }
update()
eq(#host.logs, 1, "parser error is logged")
eq(host.state.train.speed, 249.6, "and the rest is still published")

local soon = (os.time() + 600) * 1000
host.routes[ICE_TRIP] = {
  trip = {
    trainType = "ICE", vzn = "579",
    stops = {
      {
        station = { name = "Frankfurt" }, info = { passed = true },
        timetable = { scheduledDepartureTime = soon - 3600000, actualDepartureTime = soon - 3600000 },
      },
      {
        station = { name = "Mannheim" }, info = { passed = false }, track = { scheduled = "3", actual = "4" },
        timetable = { scheduledArrivalTime = soon, actualArrivalTime = soon + 300000 },
      },
      { station = { name = "Basel SBB" }, info = { passed = false }, timetable = { scheduledArrivalTime = soon + 3600000 } },
    },
  },
}
update()
train = host.state.train
eq(train.train, "ICE 579", "ice train number from the trip")
eq(#train.stops, 3, "ice stops")
eq(train.next, 2, "ice next stop")
eq(train.stops[2].name, "Mannheim", "ice stop name")
eq(train.stops[2].delay, 5, "ice delay in minutes")
eq(train.stops[2].track, "4", "ice actual track")
eq(train.stops[2].arrival, soon // 1000 + 300, "ice actual arrival")
eq(train.stops[3].delay, 0, "on time without an actual arrival")
eq(#train.history, 3, "speed history")
eq(train.max, 249.6, "top speed")

local before = #host.requests
update()
eq(#host.requests, before + 1, "stops are not fetched on every refresh")
eq(host.state.train.next, 2, "stops are kept between their fetches")

host.routes["https://iceportal.de/api1/rs/trip"] = {
  displayValue = "ICE 200", actualNextStop = 0, stops = { iceEvent("Offenburg", "2026-12-26T09:26:00Z") },
}
for _ = 1, 6 do
  update()
end
eq(host.state.train.train, "ICE 200", "the new trip endpoint is preferred")
eq(host.state.train.stops[host.state.train.next].name, "Offenburg", "next stop from the new endpoint")
host.routes["https://iceportal.de/api1/rs/trip"] = nil
for _ = 1, 6 do
  update()
end
eq(host.state.train.train, "ICE 579", "the old trip endpoint is the fallback")

host.routes["https://iceportal.de/bap/api/products"] = products
host.routes[ICE_STATUS].bapServiceStatus = "ACTIVE"
update()
eq(host.state.train.menu.available, 1, "menu is published")
before = #host.requests
update()
eq(host.state.train.menu.available, 1, "menu is kept")
eq(host.requests[#host.requests] ~= "https://iceportal.de/bap/api/products", true, "menu is not fetched every time")
host.routes[ICE_STATUS].bapServiceStatus = "INACTIVE"
update()
eq(host.state.train.menu, nil, "no menu while the restaurant takes no orders")

host.routes[ICE_STATUS] = { connection = true, speed = {}, latitude = {} }
update()
eq(host.state.train.speed, 0, "junk fields are tolerated")
host.routes[ICE_STATUS] = nil
update()
eq(host.state.train.stale, true, "a failure keeps the last data as stale")
eq(host.state.train.train, "ICE 579", "stale data is still there")
update()
update()
eq(host.state.train.error, true, "error after repeated failures")
eq(host.state.train.speed, nil, "no data once it is an error")
host.routes[ICE_STATUS] = { connection = false, speed = 100 }
update()
eq(host.state.train.error, nil, "recovers")
eq(host.state.train.stale, nil, "fresh data is not stale")
eq(info(host.state.train, "info.internet"), "internet.none", "ice without internet")

host.config.ice_enabled = false
before = #host.requests
onConfigChanged()
eq(next(host.state.train), nil, "disabled train is hidden")
update()
eq(#host.requests, before, "disabled train is not fetched")
eq(host.interval, 60000, "idles on a disabled train")

---- TGV

host.ssid = "_WIFI_LYRIA"
host.routes[TGV_GPS] = { speed = 50, altitude = 432.4, latitude = 47, longitude = 7, satellites = 9 }
update()
train = host.state.train
eq(train.train, "TGV", "tgv without travel info")
eq(train.speed, 180, "tgv speed is converted from m/s")
eq(info(train, "info.altitude"), "432 m", "tgv altitude")
eq(train.stops, nil, "no stops without travel info")
eq(#train.history, 1, "history starts over on a new train")

local function iso(time)
  return os.date("!%Y-%m-%dT%H:%M:%SZ", time)
end
local now = os.time()
host.routes[TGV_TRAVEL] = {
  identification = "9212",
  stopOvers = {
    { node = { metadatas = { { title = "Paris" } } }, schedule = { initialDepartureDate = iso(now - 3600), realDepartureDate = iso(now - 3500) } },
    { node = { metadatas = { { title = "Dijon" } } }, schedule = {
      initialArrivalDate = iso(now + 600), realArrivalDate = iso(now + 720),
      initialDepartureDate = iso(now + 700), realDepartureDate = iso(now + 820),
    } },
    { node = { metadatas = {} }, schedule = { initialArrivalDate = iso(now + 7200) } },
  },
}
update()
train = host.state.train
eq(train.train, "9212", "tgv train id")
eq(train.next, 2, "tgv next stop is found by time")
eq(train.stops[2].name, "Dijon", "tgv stop name")
eq(train.stops[2].delay, 2, "tgv delay in minutes")
eq(train.stops[3].name, "stop.unknown", "tgv stop without a name")

---- Eurostar and the data allowance

local function eurostar(used)
  host.routes["https://www.ombord.info/api/jsonp/position/"] = "(position);"
  host.routes["https://www.ombord.info/api/jsonp/user/"] = "(user);"
  host.jsonp.position =
    { speed = "80", altitude = "12.6", latitude = "51.5", longitude = "0.1", satellites = "7", cmg = "123.456", mode = "3" }
  host.jsonp.user = { data_total_used = tostring(used), data_total_limit = "1000000000" }
  host.ssid = "EurostarTrainsWiFi"
  host.monitor("wlan0: connected")
  return host.state.train
end

train = eurostar(500000000)
eq(train.speed, 288, "eurostar speed is converted from m/s")
eq(info(train, "info.heading"), "123°", "heading")
eq(train.data.remaining, 50, "data remaining")
eq(#host.notifications, 0, "no warning with plenty of data")

-- Stay on the train: the allowance comes back every sixth refresh.
local function later(used)
  host.jsonp.user = { data_total_used = tostring(used), data_total_limit = "1000000000" }
  for _ = 1, 6 do
    update()
  end
  return host.state.train
end

eq(math.round(later(960000000).data.remaining), 4, "allowance is refreshed")
eq(#host.notifications, 1, "warns at the threshold")
eq(host.notifications[1].title, "notify.low_data.title", "warning title")
later(970000000)
eq(#host.notifications, 1, "warns once")
later(920000000)
later(960000000)
eq(#host.notifications, 1, "no new warning inside the 5% hysteresis")
later(800000000)
later(960000000)
eq(#host.notifications, 2, "warns again after recovering")

host.ssid = nil
host.monitor("wlan0: disconnected")
host.jsonp.user = { data_total_used = "0", data_total_limit = "0" }
host.ssid = "EurostarTrainsWiFi"
host.monitor("wlan0: connected")
eq(host.state.train.type, "eurostar", "back on the eurostar")
eq(host.state.train.data, nil, "no data card without a limit")

host.ssid = nil
host.monitor("wlan0: disconnected")
eq(next(host.state.train), nil, "leaving the train clears the state")
eq(#host.logs, 1, "no further parser errors")

---- demo mode

before = #host.requests
host.config.demo = true
onConfigChanged()
train = host.state.train
eq(train.type, "demo", "demo mode shows a train off the train")
eq(train.stops[train.next].name, "Mannheim Hbf", "demo next stop")
eq(train.stops[train.next].delay, 5, "demo delay")
update()
eq(#host.state.train.history, 2, "demo keeps refreshing")
eq(#host.requests, before, "demo mode asks no portal")
eq(train.stops[train.destination].name, "Basel SBB", "destination is the last stop")
eq(#host.notifications, 2, "nothing to say about an unchosen destination")

-- Changes at the chosen destination, driven through the demo train.
local demoTrip = T.demoTrip
local target
T.demoTrip = function(now)
  local trip = demoTrip(now)
  for key, value in target or {} do
    trip.stops[5][key] = value
  end
  return trip
end
local function notified(change, title, message)
  target = change
  local count = #host.notifications
  for _ = 1, 6 do
    update()
  end
  eq(#host.notifications - count, title and 1 or 0, message)
  if title then
    eq(host.notifications[#host.notifications].title, `notify.{title}.title`, message)
  end
end
noctalia.state.set("destination", { train = "ICE 579", stop = "Freiburg(Breisgau) Hbf" })
train = host.state.train
eq(train.chosen, true, "choosing is applied at once")
eq(train.destination, 5, "chosen destination")
notified(nil, nil, "nothing changed")
notified({ track = "12", oldTrack = "7" }, "track", "platform change")
notified({ track = "12", delay = 3 }, nil, "a small delay is fine")
notified({ track = "12", delay = 6 }, "delay", "delay")
notified({ track = "12", delay = 8 }, nil, "delay notified once")
notified({ track = "12", delay = 8, arrival = os.time() + 500 }, "arriving", "almost there")
notified({ track = "12", delay = 8, arrival = os.time() + 400 }, nil, "almost there once")
notified({ track = "12", cancelled = true }, "cancelled", "cancelled")
notified({ track = "12", cancelled = true }, nil, "cancelled once")
noctalia.state.set("destination", {})
eq(host.state.train.chosen, false, "destination can be removed")
T.demoTrip = demoTrip

host.config.demo = false
onConfigChanged()
eq(next(host.state.train), nil, "demo mode off hides it again")

print("ok")
