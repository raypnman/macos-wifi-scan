import CoreWLAN
import Foundation

enum CLIError: LocalizedError {
    case usage(String)
    case wifiUnavailable
    case wifiOff
    var errorDescription: String? {
        switch self {
        case .usage(let message): return message
        case .wifiUnavailable: return "No Wi-Fi interface found."
        case .wifiOff: return "Wi-Fi is turned off."
        }
    }
}

let fm = FileManager.default
let configURL = ProcessInfo.processInfo.environment["WIFI_SCAN_CONFIG"].map { URL(fileURLWithPath: $0) }
    ?? fm.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support/WiFiScan/ssids.json")

func loadSSIDs() throws -> [String] {
    guard fm.fileExists(atPath: configURL.path) else { return [] }
    return try JSONDecoder().decode([String].self, from: Data(contentsOf: configURL))
}
func saveSSIDs(_ ssids: [String]) throws {
    try fm.createDirectory(at: configURL.deletingLastPathComponent(), withIntermediateDirectories: true,
                           attributes: [.posixPermissions: 0o700])
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
    try encoder.encode(ssids).write(to: configURL, options: [.atomic])
    try fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: configURL.path)
}
func validSSID(_ name: String) throws {
    guard !name.isEmpty, name.utf8.count <= 32, !name.contains("\n"), !name.contains("\r"),
          !name.contains("\0") else { throw CLIError.usage("SSID must be 1–32 UTF-8 bytes without line breaks.") }
}
func band(_ channel: CWChannel?) -> String {
    guard let channel else { return "—" }
    switch channel.channelBand.rawValue {
    case 1: return "2.4"
    case 2: return "5"
    case 3: return "6"
    default: return "?"
    }
}
func width(_ channel: CWChannel?) -> String {
    guard let channel else { return "—" }
    switch channel.channelWidth.rawValue {
    case 1: return "20"
    case 2: return "40"
    case 3: return "80"
    case 4: return "160"
    default: return "?"
    }
}
func strength(_ rssi: Int) -> String {
    if rssi == 0 { return "unknown" }
    if rssi >= -55 { return "excellent" }
    if rssi >= -67 { return "good" }
    if rssi >= -75 { return "fair" }
    return "weak"
}
func pad(_ value: String, _ size: Int) -> String {
    value.padding(toLength: max(size, value.count), withPad: " ", startingAt: 0)
}
func channelText(_ channel: CWChannel?) -> String {
    channel.map { String($0.channelNumber) } ?? "—"
}
func signalText(_ value: Int) -> String { value == 0 ? "—" : String(value) }
func snrText(_ rssi: Int, _ noise: Int) -> String {
    rssi == 0 || noise == 0 ? "—" : String(rssi - noise)
}
func wifiInterface() throws -> CWInterface {
    guard let iface = CWWiFiClient.shared().interface() else { throw CLIError.wifiUnavailable }
    guard iface.powerOn() else { throw CLIError.wifiOff }
    return iface
}

 
// Never infer the current AP from SSID or channel; require an actual BSSID match.
func isAssociatedAP(current: String?, candidate: String?) -> Bool {
    guard let current, let candidate, current.count == 17, candidate.count == 17,
          current != "00:00:00:00:00:00" else { return false }
    return current.caseInsensitiveCompare(candidate) == .orderedSame
}
func formatCurrentWiFi(ssid: String?, bssid: String?, frequency: String, channel: String, rssi: Int, noise: Int) -> String {
    "Current: \(ssid ?? "(redacted)") | BSSID \(bssid ?? "(redacted)") | \(frequency) GHz ch\(channel) | RSSI \(signalText(rssi)) dBm | SNR \(snrText(rssi, noise)) dB"
}

 
// Live link polling is lightweight; active Wi-Fi scans are more disruptive.
let liveRefreshIntervals = [1, 2, 3, 5, 10, 15, 30, 60]
let activeScanIntervals = [5, 10, 15, 30, 60, 120, 300]
func validRefreshInterval(_ value: Int, allowed: [Int], fallback: Int) -> Int {
    allowed.contains(value) ? value : fallback
}
func shouldAutoScan(enabled: Bool, visible: Bool, scanning: Bool, hasTargets: Bool) -> Bool {
    enabled && visible && !scanning && hasTargets
}

func formatScanTime(_ date: Date, timeZone: TimeZone = .current) -> String {
    let formatter = DateFormatter()
    formatter.locale = Locale(identifier: "en_US_POSIX")
    formatter.timeZone = timeZone
    formatter.dateFormat = "HH:mm:ss"
    return formatter.string(from: date)
}
