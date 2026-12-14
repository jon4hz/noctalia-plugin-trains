-- A fake Noctalia host for tests/run.sh: the active WiFi, canned HTTP
-- responses per URL, notifications and the shared state store.

local host = {
  config = { ice_enabled = true, tgv_enabled = true, eurostar_enabled = true, refresh_interval = 5, low_data_threshold = 5, demo = false },
  monitor = nil, -- the `nmcli monitor` line callback
  logs = {},
  ssid = nil,
  routes = {}, -- url -> body table (JSON) or string (JSONP of host.jsonp)
  jsonp = {}, -- stripped JSONP text -> decoded table
  requests = {},
  notifications = {},
  state = {},
  interval = nil,
}

noctalia = {
  setUpdateInterval = function(ms)
    host.interval = ms
  end,
  getConfig = function(key)
    return host.config[key]
  end,
  runAsync = function(_argv, cb)
    cb({ exitCode = 0, stdout = `no:Other\n{host.ssid and `yes:{host.ssid}\n` or ""}` })
    return true
  end,
  runStream = function(_cmd, onLine)
    host.monitor = onLine
    return true
  end,
  -- Translations are their keys.
  tr = function(key)
    return key
  end,
  log = function(message)
    table.insert(host.logs, message)
  end,
  http = function(req, cb)
    table.insert(host.requests, req.url)
    local body = host.routes[req.url]
    cb({ status = body and 200 or 0, body = body or "" })
    return true
  end,
  -- JSON bodies stay tables; JSONP bodies are strings looked up after stripping.
  json = {
    decode = function(value)
      return type(value) == "string" and host.jsonp[value] or value
    end,
  },
  notify = function(title, body)
    table.insert(host.notifications, { title = title, body = body })
  end,
  state = {
    set = function(key, value)
      host.state[key] = value
    end,
  },
}
