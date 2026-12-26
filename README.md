# noctalia-plugin-trains

traaaains, for the [Noctalia](https://noctalia.dev) shell (v5). Ported from
[gnome-shell-extension-trains](https://github.com/jon4hz/gnome-shell-extension-trains).

## Features

- **Bar widget**: the speed of your train, its next stop and the ETA at your
  destination, in any combination. Only visible
  while you are connected to an ICE (`WIFIonICE`), TGV Lyria (`_WIFI_LYRIA`)
  or Eurostar (`EurostarTrainsWiFi`) WiFi
- **Panel**: click the widget for a speed graph, the position (click it for
  a map) and whatever else the on-board portal knows (series, altitude, ...)
- **Next stops** (ICE, TGV Lyria): arrival times, delays and the platform,
  plus platform changes, cancelled and extra stops on newer ICE portals
- **Destination**: the ETA and time left to the last stop, and a small map of
  the trip (ICE, click it for the live map on the portal). Click another stop in
  the panel to make it your destination and get notified shortly before it, and
  when it is cancelled, changes platform or gets another 5 minutes of delay
- **Restaurant** (ICE): whether you can order at your seat and what is sold out,
  with a link to the menu
- **Eurostar data allowance**: usage in the panel and a notification when it
  runs low
- Follows NetworkManager instead of polling, so it does nothing off the train
- English, German and French

## Requirements

- Noctalia 5.6 or newer (plugin API 55)
- NetworkManager (`nmcli`) to find the active WiFi
- `xdg-open` to open the position in a map

## Installation

```sh
noctalia msg plugins source add jon4hz-trains git https://github.com/jon4hz/noctalia-plugin-trains
noctalia msg plugins enable jon4hz/trains
```

For development, add the checkout as a path source instead:

```sh
noctalia msg plugins source add trains-dev path ~/path/to/noctalia-plugin-trains
```

Enabling the plugin does not put anything on the bar. Add the **Trains**
widget from the bar settings, or in `config.toml`:

```toml
[widget.trains]
type = "jon4hz/trains:widget"

[bar.default]
end = ["trains"]
```

## Configuration

Open **Settings → Plugins → Trains** (the gear on the plugin's row).

| Setting | Default | |
| --- | --- | --- |
| ICE, TGV Lyria, Eurostar | on | Which trains to fetch infos from |
| Refresh interval | 5 seconds | 1 to 600, only while on a train |
| Low data threshold | 5 % | Remaining data allowance that triggers the notification |
| Arrival notice | 10 minutes | How long before the chosen destination to notify, 0 is off |
| Speed unit | km/h | km/h or mph |
| Demo mode (advanced) | off | Shows a made-up train when you are not on one |

The bar widget has its own settings: turn the speed, the next stop and the
destination on or off, and pick whether stops show their name, arrival and time
left.

## Commands

```sh
noctalia msg panel-toggle jon4hz/trains:panel
noctalia msg plugin jon4hz/trains:service all refresh
```

## Development

```sh
noctalia plugins lint .
tests/run.sh   # needs luau
```

The country outlines in `trains/lib/borders.luau` are simplified from
[Natural Earth](https://www.naturalearthdata.com) (public domain).

## License

GPL-3.0-or-later, see [LICENSE](LICENSE).
