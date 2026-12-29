# Steam Controller

Shows your Steam Controller's battery in the Noctalia bar. Click it to switch the controller between gamepad and keyboard/mouse mode, buzz it, or turn it off.

## Plugin

| Field | Value |
| --- | --- |
| ID | `morettimarco/steam-controller` |
| Entries | Bar widget: `bar`; panel: `panel`; service: `service` |

## Requirements

- Linux with the `hid_steam` kernel driver, and a kernel new enough to support your controller.
- A Steam Controller:

  | Controller | Battery | Identify and Power off |
  | --- | --- | --- |
  | 2026 model on the wireless Puck | Tested | Tested |
  | 2026 model over a USB cable | Tested | Identify should work. Power off isn't available: the controller stays on while plugged in |
  | 2026 model over Bluetooth | Should work, untested | Should work, untested |
  | 2015 model | Should work, untested | Not supported |

- `python3`, for Identify, Power off, and the battery while Steam is running. Everything else works without it.
- `pkexec` and a running polkit agent, to change "Identify as keyboard".
- Access to the controller's device files for your user. The udev rules that come with Steam (often packaged as `steam-devices`) give it.

## Usage

Add the Steam Controller widget to your bar in Noctalia's settings. It shows the battery percentage, a charging icon while the controller charges, and turns red when the battery is low. With several controllers, it shows the lowest one. Hover over it for details.

Click the widget to open the panel, or run:

```sh
noctalia msg panel-toggle morettimarco/steam-controller:panel
```

In the panel you can see the battery's voltage, temperature and charging current, and use:

- **Identify**: buzzes the controller three times.
- **Power off**: turns the controller off. Click it a second time to confirm.
- **Identify as keyboard**: makes the controller act as a mouse and keyboard, also known as lizard mode. Turn it off to play games outside Steam. It asks for your password each time.

## Settings

| Setting | Type | Default | Description |
| --- | --- | --- | --- |
| `notify_low` | `bool` | `true` | Low battery notification. Notifies once each time the battery runs low. |
| `low_threshold` | `int` | `20` | Low battery level, in percent, 5 to 50. |
| `show_percent` | `bool` | `true` | Show percentage next to the icon, or below it on a vertical bar. Bar widget setting. |
| `hide_when_disconnected` | `bool` | `false` | Hide the bar widget when no controller is connected. |

## Notes

- "Identify as keyboard" applies to all your controllers and lasts until you restart or the driver reloads. To make it permanent, set the `lizard_mode` option of `hid_steam` in your modprobe configuration.
- While Steam is using a controller, a change to "Identify as keyboard" applies once Steam lets go of it.
- After you turn on a controller, the widget can show "…" for a few seconds until the first battery reading arrives.
- What the plugin reads, runs and writes:
  - Every 5 seconds it reads the battery from `/sys/class/power_supply` and the current mode from `/sys/module/hid_steam/parameters/lizard_mode`.
  - Steam hides the battery from the system while it uses the controller. The plugin then runs `python3` with the bundled `bin/steam-controller-hid`, which looks through `/proc` for programs that have the controller open and reads the battery reports from the same `/dev/hidraw` device. It stops when the other program closes the controller, and never opens the device in the background on its own, because that would disconnect the gamepad from running games.
  - Those reports also contain button and stick input. The script discards it.
  - Identify uses the gamepad's normal rumble. While Steam is using the controller, it sends the buzz through `/dev/hidraw` instead.
  - Power off sends the shutdown command through `/dev/hidraw`.
  - Changing "Identify as keyboard" runs `pkexec /bin/sh` with a fixed command that writes `Y` or `N` to `/sys/module/hid_steam/parameters/lizard_mode`. Nothing else runs as root.
  - It makes no network requests and saves no files.

## AI disclosure

This plugin was written with the help of AI and tested on real hardware.
