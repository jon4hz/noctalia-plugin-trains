--!nonstrict
-- Helpers shared by the entries: which train a WiFi belongs to, turning each
-- on-board portal's responses into one shape, and formatting for display.
--
-- Every portal has a main response, fetched every refresh:
--
--   { train, speed (km/h), lat?, lon?, info = { { label, value } } }
--
-- and a slower "extra" response that is merged over it:
--
--   { train?, stops? = { stop }, progress? (0 to 1), data? }
--
-- where a stop is
--
--   { name, arrival?, departure?, delay, track?, oldTrack?, passed?, here?,
--     cancelled?, additional?, notices? = { text } }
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

---- ICE

local function row(info, label, value)
  if text(value) then
    table.insert(info, { tr(label), text(value) })
  end
end

local ICE_INTERNET = { HIGH = true, MIDDLE = true, LOW = true, NO_INFO = true }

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
  }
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
  local progress = tonumber(trip.progress)
  return {
    train = text(trip.displayValue),
    stops = stops,
    progress = progress and math.clamp(progress / 100, 0, 1),
  }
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
  return { stops = stops, progress = 0.2, data = { used = 6.2e8, total = 1e9, remaining = 38 } }
end

return T
