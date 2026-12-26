--!nonstrict
-- Trains service - the headless [[service]] entry. It watches NetworkManager
-- for the active WiFi and, while that is a known and enabled train, asks the
-- on-board portal for the train's data every refresh interval. Published as
-- the `train` state key:
--
--   {}                       not on a train (the `demo` setting fakes one)
--   { type, error = true }   on a train, the portal keeps failing
--   { type, train, speed, lat?, lon?, info, stops?, next?, data?,
--     history, max, stale? }
--
-- speed, history and max are km/h, next is the index of the next stop and
-- stale marks the last good data while the portal is failing. See
-- lib/trains.luau for the rest.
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
local MAX_FAILURES = 3 -- failed refreshes in a row before the last good data is dropped
local HISTORY = 120 -- speed samples kept for the panel's graph
local IDLE_INTERVAL = 60000 -- WiFi check off the train, should `nmcli monitor` have died

-- Everything known about the current stay on a train WiFi, nil off the train.
local conn = nil
local detecting = false
local detectAgain = false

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
    c.extra = extra or c.extra
    for key, value in c.extra do
      data[key] = value
    end
    data.type = c.kind
    data.next = T.nextStop(data.stops, os.time())
    table.insert(c.history, data.speed)
    if #c.history > HISTORY then
      table.remove(c.history, 1)
    end
    c.max = math.max(c.max, data.speed)
    data.history, data.max = c.history, c.max
    if data.data then
      checkLowData(c, data.data)
    end
    c.last = data
    publish(data)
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
      conn = kind and { kind = kind, extra = {}, failures = 0, history = {}, max = 0, ticks = 0 } or nil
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

publish({})
applyInterval()
-- One line per network change, so joining or leaving a train is noticed
-- without polling.
noctalia.runStream("nmcli monitor", function(_line)
  detect()
end)
detect()
