--!nonstrict
-- Helpers shared by the entries: which train a WiFi belongs to, turning each
-- on-board portal's responses into one shape, and formatting for display.
--
-- Every portal has a main response, fetched every refresh:
--
--   { train, speed (km/h), lat?, lon?, info = { { label, value } }, restaurant? }
--
-- where restaurant is the state of ordering at the seat: "ACTIVE", "PAUSED" or
-- "INACTIVE".
--
-- and a slower "extra" response that is merged over it:
--
--   { train?, stops? = { stop }, data? }
--
-- where a stop is
--
--   { name, arrival?, departure?, delay, track?, oldTrack?, passed?, here?,
--     cancelled?, additional?, notices? = { text }, lat?, lon? }
--
-- oldTrack is the scheduled platform when it changed, here marks the stop the
-- train is standing at. Times are unix seconds, delay is in minutes.

local T = {}
local tr = noctalia.tr

T.SSIDS = {
  WIFIonICE = "ice",
  _WIFI_LYRIA = "tgv",
  EurostarTrainsWiFi = "eurostar",
}

-- The train type for the output of `nmcli -t -f active,ssid device wifi`,
-- nil when the active WiFi is not a known train.
function T.detect(nmcli)
  for line in string.gmatch(nmcli, "[^\n]+") do
    local ssid = string.match(line, "^yes:(.*)$")
    if ssid then
      return T.SSIDS[ssid]
    end
  end
  return nil
end

---- display

-- km/h as a whole number in the user's unit ("kmh" or "mph").
function T.speed(kmh, unit)
  return math.round(unit == "mph" and kmh / 1.609344 or kmh)
end

function T.megabytes(bytes)
  return string.format("%.2f", bytes / 1e6)
end

function T.coordinates(latitude, longitude)
  return string.format(
    "%.4f°%s, %.4f°%s",
    math.abs(latitude),
    latitude >= 0 and "N" or "S",
    math.abs(longitude),
    longitude >= 0 and "E" or "W"
  )
end

-- "14:32" in the shell's time format, "14:32 (+5)" when late.
function T.arrival(stop)
  local text = stop.arrival and noctalia.formatTime(noctalia.timeFormat(), stop.arrival) or ""
  return stop.delay > 0 and `{text} (+{stop.delay})` or text
end

-- "2 h 05 min" or "5 min", started minutes count.
function T.duration(seconds)
  local minutes = math.max(0, math.ceil(seconds / 60))
  if minutes < 60 then
    return `{minutes} min`
  end
  return string.format("%d h %02d min", minutes // 60, minutes % 60)
end

-- "16:34 (+5) · 2 h 05 min", the arrival and how long it takes until then.
function T.eta(stop, now)
  if stop.cancelled then
    return tr("stop.cancelled")
  end
  return stop.arrival and `{T.arrival(stop)} · {T.duration(stop.arrival - now)}` or T.arrival(stop)
end

-- Station names without what the bar has no room for: "Frankfurt(M) Flughafen
-- Fernbf" is "Frankfurt Flughafen".
function T.shortName(name)
  local short = string.gsub(name, "%s*%b()%s*", " ")
  short = string.gsub(short, "%s+Hbf$", "")
  short = string.gsub(short, "%s+Fernbf$", "")
  short = string.match(short, "^%s*(.-)%s*$")
  return short ~= "" and short or name
end

-- "1h53" or "12m".
function T.shortDuration(seconds)
  local minutes = math.max(0, math.ceil(seconds / 60))
  return minutes < 60 and `{minutes}m` or string.format("%dh%02d", minutes // 60, minutes % 60)
end

-- What one stop adds to the bar, see T.barParts.
local function stopParts(parts, glyph, stop, options, now)
  local where = {}
  if options.show_name then
    local name = T.shortName(stop.name)
    table.insert(where, stop.here and tr("stop.now_at", { stop = name }) or name)
  end
  if stop.cancelled then
    table.insert(where, tr("stop.cancelled"))
  elseif options.show_arrival and stop.arrival and not (stop.here and options.show_name) then
    table.insert(where, T.arrival(stop))
  end
  if #where > 0 then
    table.insert(parts, { glyph = glyph, text = table.concat(where, " ") })
  end
  if options.show_time_left and stop.arrival and not stop.cancelled and not stop.here then
    table.insert(parts, { glyph = #where == 0 and glyph or nil, text = T.shortDuration(stop.arrival - now) })
  end
end

-- The bar content as a list of { glyph?, text }. speed is the formatted speed,
-- options are the widget's settings. Falls back to the speed when nothing else
-- is left to show.
function T.barParts(train, speed, options, now)
  local parts = {}
  if options.show_speed then
    table.insert(parts, { text = speed })
  end
  local both = options.show_next_stop and options.show_destination
  if options.show_next_stop and train.next then
    stopParts(parts, "map-pin", train.stops[train.next], options, now)
  end
  if options.show_destination and train.destination and not (both and train.destination == train.next) then
    stopParts(parts, "flag", train.stops[train.destination], options, now)
  end
  return #parts > 0 and parts or { { text = speed } }
end

-- "Platform 4", "Platform 4 (was 3)" when it changed, nil when unknown.
function T.track(stop)
  if not stop.track then
    return nil
  end
  return stop.oldTrack and tr("stop.track_changed", { track = stop.track, old = stop.oldTrack })
    or tr("stop.track", { track = stop.track })
end

---- stops

-- ISO 8601 to unix seconds, nil when it is not one. No offset means UTC.
function T.isoTime(text)
  if type(text) ~= "string" then
    return nil
  end
  local year, month, day, hour, min, sec, rest = string.match(text, "^(%d+)-(%d+)-(%d+)[T ](%d+):(%d+):?(%d*)(.*)$")
  if not year then
    return nil
  end
  -- Luau's os.time reads the table as UTC.
  local time = os.time({
    year = tonumber(year),
    month = tonumber(month),
    day = tonumber(day),
    hour = tonumber(hour),
    min = tonumber(min),
    sec = tonumber(sec) or 0,
  })
  local sign, offsetHours, offsetMinutes = string.match(rest, "([+-])(%d%d):?(%d%d)$")
  if sign then
    time -= (sign == "+" and 1 or -1) * ((tonumber(offsetHours) :: number) * 3600 + (tonumber(offsetMinutes) :: number) * 60)
  end
  return time
end

local function text(value)
  return (type(value) == "string" or type(value) == "number") and tostring(value) or nil
end

-- The first stop is only departed from, so it shows its departure.
local function stop(name, scheduledArrival, realArrival, scheduledDeparture, realDeparture)
  local scheduled = scheduledArrival or scheduledDeparture
  local actual = scheduledArrival and (realArrival or scheduledArrival) or realDeparture or scheduledDeparture
  return {
    name = text(name) or tr("stop.unknown"),
    arrival = actual,
    departure = realDeparture or scheduledDeparture,
    delay = scheduled and math.max(0, math.round((actual - scheduled) / 60)) or 0,
  }
end

local function setTrack(entry, scheduled, actual)
  scheduled, actual = text(scheduled), text(actual)
  entry.track = actual or scheduled
  entry.oldTrack = scheduled ~= entry.track and scheduled or nil
end

-- Index of the first stop the train has not left yet, nil at the end of the
-- line. Cancelled stops do not count. Portals that do not say which stops are passed are judged by time.
function T.nextStop(stops, now)
  for index, item in stops or {} do
    local passed = item.passed
    if passed == nil then
      passed = (item.departure or item.arrival or 0) < now
    end
    if not passed and not item.cancelled then
      return index
    end
  end
  return nil
end

-- Index of the last stop the train really goes to.
function T.lastStop(stops)
  for index = #stops, 1, -1 do
    if not stops[index].cancelled then
      return index
    end
  end
  return nil
end

-- Index of the destination and whether the user chose it. choice is
-- { train, stop }; without one that is still ahead it is the last stop.
function T.destination(stops, nextIndex, train, choice)
  if not nextIndex then
    return nil, false
  end
  if type(choice) == "table" and choice.train == train then
    for index, item in stops do
      local ahead = index >= nextIndex or (item.cancelled and not item.passed)
      if ahead and item.name == choice.stop then
        return index, true
      end
    end
  end
  return T.lastStop(stops), false
end

---- map

local FOLD = { ["ä"] = "ae", ["ö"] = "oe", ["ü"] = "ue", ["Ä"] = "ae", ["Ö"] = "oe", ["Ü"] = "ue", ["ß"] = "ss" }
local GENERIC = { hbf = true, hb = true, bf = true, fernbf = true, hauptbahnhof = true, bahnhof = true, fernbahnhof = true }

-- "Frankfurt(M) Flughafen Fernbf" is { "frankfurt", "flughafen" }.
local function words(name)
  name = string.gsub(name, "%b()", " ")
  name = string.gsub(name, "[\195][\128-\191]", FOLD)
  local list = {}
  for word in string.gmatch(string.lower(name), "%w+") do
    if not GENERIC[word] then
      table.insert(list, word)
    end
  end
  return list
end

-- https://iceportal.de/api1/rs/pois/map/{south}/{west}/{north}/{east}
-- Only the stations: { { city, slug, lat, lon } }. Their titles are headlines,
-- so the link (/staedtejournal/koeln/koeln_hauptbahnhof) has to name them.
function T.iceStations(body)
  local stations = {}
  for _, poi in body.pois do
    local city, slug = string.match(poi.navigation and text(poi.navigation.href) or "", "^/staedtejournal/([^/]+)/([^/]+)$")
    if city and poi.category and poi.category.id == "poi-bahnhof" and poi.position then
      table.insert(stations, { city = city, slug = slug, lat = tonumber(poi.position.latitude), lon = tonumber(poi.position.longitude) })
    end
  end
  return stations
end

-- How many other words a station's link has, nil when it lacks a wanted one.
local function otherWords(wanted, station)
  local known, extra = {}, 0
  for _, word in words(station.city) do
    known[word] = true
  end
  for _, word in words(station.slug) do
    if not known[word] and not table.find(wanted, word) then
      extra += 1
    end
    known[word] = true
  end
  for _, word in wanted do
    if not known[word] then
      return nil
    end
  end
  return extra
end

-- The station all the words fit, the one with the fewest other words in its
-- link: "Hamburg Hbf" is not hamburg_altona_bahnhof.
local function findStation(wanted, stations)
  local best, bestExtra = nil, math.huge
  for _, station in stations do
    -- The city first, comparing all words of all stations exceeds the CPU
    -- budget of a callback.
    if wanted[1] and string.find(station.city, wanted[1], 1, true) then
      local extra = otherWords(wanted, station)
      if extra and extra < bestExtra then
        best, bestExtra = station, extra
      end
    end
  end
  return best
end

-- Adds the positions to the stops that are among the stations.
function T.locate(stops, stations)
  for _, item in stops do
    local station = findStation(words(item.name), stations)
      or findStation(words(string.match(item.name, "^[^/]*") or ""), stations)
    if station then
      item.lat, item.lon = station.lat, station.lon
    end
  end
end

local ESCAPES = { ["&"] = "&amp;", ["<"] = "&lt;", [">"] = "&gt;" }

-- The trip as an SVG with north up: the line, a dot per stop, as many names as
-- fit and the train, over the borders of lib/borders.luau. colors are "#RRGGBB"
-- values. nil without enough positions.
function T.mapSvg(train, colors, width, height, borders)
  local points = {}
  for index, item in train.stops or {} do
    if item.lat and item.lon and not item.cancelled then
      table.insert(points, { lat = item.lat, lon = item.lon, name = T.shortName(item.name), index = index })
    end
  end
  if #points < 2 then
    return nil
  end
  local here = train.lat and train.lon and { lat = train.lat, lon = train.lon } or nil
  local all = table.clone(points)
  table.insert(all, here)
  local south, north, west, east = math.huge, -math.huge, math.huge, -math.huge
  for _, point in all do
    south, north = math.min(south, point.lat), math.max(north, point.lat)
    west, east = math.min(west, point.lon), math.max(east, point.lon)
  end
  local squeeze = math.cos(math.rad((south + north) / 2))
  local pad = 14
  local scale = math.min(
    (width - 2 * pad) / math.max((east - west) * squeeze, 0.01),
    (height - 2 * pad) / math.max(north - south, 0.01)
  )
  local function project(lon, lat)
    return width / 2 + (lon - (west + east) / 2) * squeeze * scale, height / 2 - (lat - (south + north) / 2) * scale
  end
  for _, point in all do
    point.x, point.y = project(point.lon, point.lat)
  end

  local out = { `<svg xmlns="http://www.w3.org/2000/svg" width="{width}" height="{height}" viewBox="0 0 {width} {height}">` }
  local path = {}
  for _, border in borders or {} do
    for index = 1, #border, 2 do
      local x, y = project(border[index], border[index + 1])
      table.insert(path, string.format("%s%.0f %.0f", index == 1 and "M" or "L", x, y))
    end
  end
  if #path > 0 then
    table.insert(out, `<path d="{table.concat(path)}" fill="none" stroke="{colors.border}" stroke-width="1" stroke-linejoin="round"/>`)
  end
  local upcoming = train.next or math.huge
  local function polyline(list, color)
    local coordinates = {}
    for _, point in list do
      table.insert(coordinates, string.format("%.0f,%.0f", point.x, point.y))
    end
    table.insert(out, `<polyline points="{table.concat(coordinates, " ")}" fill="none" stroke="{color}" stroke-width="2.5" stroke-linejoin="round"/>`)
  end
  local done, ahead = {}, {}
  for _, point in points do
    table.insert(point.index < upcoming and done or ahead, point)
  end
  if here then
    table.insert(done, here)
    table.insert(ahead, 1, here)
  elseif #done > 0 then
    table.insert(ahead, 1, done[#done])
  end
  polyline(ahead, colors.line)
  polyline(done, colors.accent)

  -- Names go on the side the line does not turn to.
  for index, point in points do
    local before, after = points[index - 1] or points[index + 1], points[index + 1] or points[index - 1]
    point.left = before.x + after.x > 2 * point.x
  end

  -- The important names first, others only where there is room.
  local order = table.clone(points)
  local function weight(point)
    return point.index == train.next and 1 or point.index == train.destination and 2
      or (point == points[1] or point == points[#points]) and 3 or 4
  end
  table.sort(order, function(a, b)
    if weight(a) ~= weight(b) then
      return weight(a) < weight(b)
    end
    return a.index < b.index
  end)
  local labels = {}
  for _, point in order do
    local big = weight(point) < 3
    local color = point.index < upcoming and colors.accent or point.index == train.destination and colors.accent or colors.text
    table.insert(out, string.format('<circle cx="%.0f" cy="%.0f" r="%s" fill="%s"/>', point.x, point.y, big and "5" or "3", color))
    local free = true
    for _, y in labels do
      free = free and math.abs(y - point.y) >= 14
    end
    if free then
      table.insert(labels, point.y)
      local left = point.left
      table.insert(out, string.format(
        '<text x="%.0f" y="%.0f" text-anchor="%s" font-family="%s" font-size="11"%s fill="%s">%s</text>',
        point.x + (left and -9 or 9),
        point.y + 4,
        left and "end" or "start",
        (string.gsub(colors.font or "sans-serif", '[&<>"]', "")),
        big and ' font-weight="bold"' or "",
        big and colors.text or colors.muted,
        (string.gsub(point.name, "[&<>]", ESCAPES))
      ))
    end
  end
  if here then
    table.insert(out, string.format('<circle cx="%.0f" cy="%.0f" r="9" fill="%s" fill-opacity="0.35"/>', here.x, here.y, colors.accent))
    table.insert(out, string.format('<circle cx="%.0f" cy="%.0f" r="5" fill="%s" stroke="%s" stroke-width="2"/>', here.x, here.y, colors.accent, colors.text))
  end
  table.insert(out, "</svg>")
  return table.concat(out)
end

---- ICE

local function row(info, label, value)
  if text(value) then
    table.insert(info, { tr(label), text(value) })
  end
end

local ICE_INTERNET = { HIGH = true, MIDDLE = true, LOW = true, NO_INFO = true }

-- "Bestellen am Platz", anything else counts as inactive like on the portal.
local BAP = { ACTIVE = "ACTIVE", PAUSED = "PAUSED" }

-- https://iceportal.de/api1/rs/status
function T.ice(status)
  local internet = status.internet
  if not status.connection then
    internet = tr("internet.none")
  elseif ICE_INTERNET[internet] then
    internet = tr(`internet.{internet}`)
  end
  local info = {}
  row(info, "info.trainset", status.tzn)
  row(info, "info.series", status.series)
  row(info, "info.class", status.wagonClass)
  row(info, "info.gps", status.gpsStatus)
  row(info, "info.internet", internet)
  return {
    train = text(status.tzn) and `{text(status.trainType) or "ICE"} {status.tzn}` or "ICE",
    speed = tonumber(status.speed) or 0,
    lat = tonumber(status.latitude),
    lon = tonumber(status.longitude),
    info = info,
    restaurant = type(status.bapServiceStatus) == "string" and (BAP[status.bapServiceStatus] or "INACTIVE") or nil,
  }
end

-- https://iceportal.de/bap/api/products
-- Entries without a category are sizes and side choices of others.
function T.iceMenu(products)
  local menu = { total = 0, available = 0, soldOut = {} }
  local seen = {}
  for _, item in products do
    local status = type(item.status) == "table" and item.status or {}
    local name = text(item.title)
    if status.visible == true and name and (text(item.category) or "") ~= "" and not seen[name] then
      seen[name] = true
      menu.total += 1
      if status.available == true then
        menu.available += 1
      else
        table.insert(menu.soldOut, name)
      end
    end
  end
  return menu
end

local function seconds(milliseconds)
  milliseconds = tonumber(milliseconds)
  return milliseconds and milliseconds // 1000
end

-- https://iceportal.de/api1/rs/trip
-- One event per stop: the departure of the first one, the arrival at the rest.
function T.iceTrip(trip)
  -- Zero-based. The train stands at the current stop, if there is one.
  local current = tonumber(trip.actualCurrentStop)
  local upcoming = current or tonumber(trip.actualNextStop)
  local stops = {}
  for index, item in trip.stops do
    local scheduled, actual = T.isoTime(item.scheduledTime), T.isoTime(item.actualTime)
    local entry
    if item.eventType == "DEPARTURE" then
      entry = stop(item.stationName, nil, nil, scheduled, actual)
    else
      entry = stop(item.stationName, scheduled, actual, nil, nil)
    end
    setTrack(entry, item.scheduledPlatform, item.actualPlatform)
    entry.cancelled = item.cancelled == true
    entry.additional = item.additional == true
    entry.here = index - 1 == current
    if upcoming then
      entry.passed = index - 1 < upcoming
    end
    entry.notices = {}
    for _, notice in type(item.notifications) == "table" and item.notifications or {} do
      if type(notice) == "table" and text(notice.text) then
        table.insert(entry.notices, text(notice.text))
      end
    end
    table.insert(stops, entry)
  end
  return { train = text(trip.displayValue), stops = stops }
end

-- https://iceportal.de/api1/rs/tripInfo/trip, the older version of the above
function T.iceTripInfo(body)
  local trip = type(body.trip) == "table" and body.trip or {}
  local stops = {}
  for _, item in trip.stops or {} do
    local timetable = item.timetable or {}
    local entry = stop(
      item.station and item.station.name,
      seconds(timetable.scheduledArrivalTime),
      seconds(timetable.actualArrivalTime),
      seconds(timetable.scheduledDepartureTime),
      seconds(timetable.actualDepartureTime)
    )
    if item.track then
      setTrack(entry, item.track.scheduled, item.track.actual)
    end
    entry.passed = item.info ~= nil and item.info.passed == true
    table.insert(stops, entry)
  end
  return {
    train = text(trip.vzn) and `{text(trip.trainType) or "ICE"} {trip.vzn}` or nil,
    stops = stops,
  }
end

---- TGV Lyria

-- https://wifi.tgv-lyria.com/api/train/gps/position/ (speed in m/s)
function T.tgv(gps)
  local info = {}
  row(info, "info.altitude", tonumber(gps.altitude) and `{math.round(gps.altitude)} m`)
  row(info, "info.satellites", gps.satellites)
  return {
    train = "TGV",
    speed = (tonumber(gps.speed) or 0) * 3.6,
    lat = tonumber(gps.latitude),
    lon = tonumber(gps.longitude),
    info = info,
  }
end

-- https://wifi.tgv-lyria.com/api/travel/
function T.tgvTrip(travel)
  local stops = {}
  for _, item in travel.stopOvers or {} do
    local meta = item.node and item.node.metadatas and item.node.metadatas[1]
    local schedule = item.schedule or {}
    table.insert(stops, stop(
      meta and meta.title,
      T.isoTime(schedule.initialArrivalDate),
      T.isoTime(schedule.realArrivalDate),
      T.isoTime(schedule.initialDepartureDate),
      T.isoTime(schedule.realDepartureDate)
    ))
  end
  return { train = text(travel.identification), stops = stops }
end

---- Eurostar

-- The ombord API answers JSONP without a callback name: `({...});`
function T.jsonp(body)
  return (string.gsub(string.gsub(body, "^%s*%(", ""), "%);?%s*$", ""))
end

-- https://www.ombord.info/api/jsonp/position/ (all values are strings, speed
-- in m/s)
function T.eurostar(position)
  local info = {}
  local altitude, heading = tonumber(position.altitude), tonumber(position.cmg)
  row(info, "info.altitude", altitude and `{math.round(altitude)} m`)
  row(info, "info.satellites", position.satellites)
  row(info, "info.heading", heading and string.format("%.0f°", heading))
  row(info, "info.gps_mode", position.mode)
  return {
    train = "Eurostar",
    speed = (tonumber(position.speed) or 0) * 3.6,
    lat = tonumber(position.latitude),
    lon = tonumber(position.longitude),
    info = info,
  }
end

-- https://www.ombord.info/api/jsonp/user/
function T.eurostarUser(user)
  local used = tonumber(user.data_total_used)
  local total = tonumber(user.data_total_limit)
  if not used or not total or total <= 0 then
    return {}
  end
  return { data = { used = used, total = total, remaining = (total - used) / total * 100 } }
end

---- demo

-- A made-up train for looking at the widget and the panel at home.
function T.demo(tick)
  return {
    train = "ICE 579",
    speed = 200 + 90 * math.sin(tick / 4),
    lat = 49.4875 - tick * 0.001,
    lon = 8.466,
    info = { { tr("info.trainset"), "Tz9012" }, { tr("info.series"), "412" }, { tr("info.internet"), tr("internet.HIGH") } },
    restaurant = "ACTIVE",
    menu = { total = 80, available = 78, soldOut = { "Currywurst", "Mayo" } },
  }
end

function T.demoTrip(now)
  local stops = {}
  for index, name in { "Frankfurt(Main)Hbf", "Mannheim Hbf", "Karlsruhe Hbf", "Offenburg", "Freiburg(Breisgau) Hbf", "Basel Bad Bf", "Basel SBB" } do
    local scheduled = now + (index - 2) * 1500 + 420
    local entry = stop(name, scheduled, scheduled + (index < 5 and 300 or 0), scheduled + 120, nil)
    setTrack(entry, index + 2, index == 3 and 9 or index + 2)
    entry.cancelled = index == 4
    entry.additional = index == 6
    table.insert(stops, entry)
  end
  return { stops = stops, data = { used = 6.2e8, total = 1e9, remaining = 38 } }
end

return T
