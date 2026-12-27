# macOS Wi-Fi Scan

A small native macOS menu bar app and Swift CLI for inspecting Wi-Fi channels, frequency bands, signal (RSSI), noise, SNR, and the current connection. Save an editable list of SSIDs so you can scan the networks you care about without retyping them.

The menu bar displays the current band, channel and RSSI. Click it to open the scanner, add/remove saved SSIDs, scan saved or all visible networks, and copy the result with the associated BSSID. The currently associated AP is highlighted and marked in copied scan results when its BSSID is available. Current-link readings refresh on a configurable 1–60 second interval (default 3s). Auto Scan is optional, off by default, and can scan Saved SSIDs or All with a configurable 5–300 second interval (default 15s). It only runs while the popover is open and stops when the popover closes; scans never overlap. The selected intervals are kept locally.

## Requirements

- macOS 13 or later with Wi-Fi hardware (tested on macOS 27)
- Xcode Command Line Tools (Swift compiler) to build: `xcode-select --install`

## Build and install

```sh
make
make test
make install-app
open "$HOME/Applications/Wi-Fi Scan.app"
```

The app lives in your menu bar, not the Dock. Install the CLI companion if desired:

```sh
make install
```

The default CLI install directory is `~/.local/bin`. Add it to your PATH if needed, or use the full path. Override with `make install PREFIX=/your/preferred/bin`. The app installs to `~/Applications` by default; override with `APP_DIR`.

## CLI usage

```sh
wifi-scan add "Example Hotel" "Home WiFi"
wifi-scan list
wifi-scan
wifi-scan scan "Another Network"
wifi-scan status
wifi-scan watch 3
wifi-scan scan --all
wifi-scan remove "Example Hotel"
```

The GUI and CLI share a local SSID list at `~/Library/Application Support/WiFiScan/ssids.json`. It is not part of the repository. `WIFI_SCAN_CONFIG` can override the config file for testing. Rows are sorted by RSSI (strongest first) for each SSID. `watch` only measures the current connection; press Ctrl-C to stop. Active scans do not request disconnection or association changes.

macOS may redact SSID/BSSID in accordance with Location Services permissions. Click **Allow Location Access** in the menu bar app only if you want to authorize the OS to provide these Wi-Fi identifiers. The app requests authorization on demand, never calls location-update APIs, and does not collect, store or transmit geographic coordinates. If access was denied, enable it manually under System Settings → Privacy & Security → Location Services. After granting access, scan again; macOS can still redact some fields. CLI permission is process-specific, so authorization of the GUI may not unredact a direct CLI scan. No passwords, Wi-Fi setting changes, or telemetry.
