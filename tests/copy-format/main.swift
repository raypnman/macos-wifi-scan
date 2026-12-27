import Foundation

let a = "02:00:00:00:00:01"
let b = "02:00:00:00:00:02"
let c = "02:AA:BB:CC:DD:EE"
precondition(isAssociatedAP(current: a, candidate: a))
precondition(isAssociatedAP(current: c, candidate: c.lowercased()))
precondition(!isAssociatedAP(current: a, candidate: b))
precondition(!isAssociatedAP(current: nil, candidate: nil))
precondition(!isAssociatedAP(current: nil, candidate: a))
precondition(!isAssociatedAP(current: "00:00:00:00:00:00", candidate: "00:00:00:00:00:00"))
let line = formatCurrentWiFi(ssid: "Example", bssid: a, frequency: "5", channel: "48", rssi: -61, noise: -95)
precondition(line == "Current: Example | BSSID 02:00:00:00:00:01 | 5 GHz ch48 | RSSI -61 dBm | SNR 34 dB")
precondition(formatCurrentWiFi(ssid: nil, bssid: nil, frequency: "—", channel: "—", rssi: 0, noise: 0).contains("BSSID (redacted)"))
print("PASS: current BSSID copy header, exact associated AP matching and redaction")
