import CoreWLAN
import Foundation

func row(_ values: [String]) -> String {
    zip(values, [5, 6, 7, 8, 8, 6, 20, 10]).map { pad($0.0, $0.1) }.joined(separator: " ")
}
func status(_ iface: CWInterface) {
    let ssid = iface.ssid() ?? "(unavailable)"
    let bssid = iface.bssid() ?? "(redacted)"
    let channel = iface.wlanChannel()
    let rssi = iface.rssiValue(), noise = iface.noiseMeasurement()
    print("Current Wi-Fi: \(ssid)  BSSID: \(bssid)")
    print("  CH \(channelText(channel))  Band \(band(channel)) GHz  Width \(width(channel)) MHz  RSSI \(signalText(rssi)) dBm  Noise \(signalText(noise)) dBm  SNR \(snrText(rssi, noise)) dB  Tx \(String(format: "%.1f", iface.transmitRate())) Mbps")
}
func scan(_ iface: CWInterface, targets: [String], all: Bool = false) throws {
    status(iface)
    let currentBSSID = iface.bssid()
    let description = all ? "all visible networks" : targets.joined(separator: ", ")
    print("\nScanning \(description)…")
    print(row(["CH", "GHz", "MHz", "RSSI", "Noise", "SNR", "BSSID", "Signal"]))
    var sawRedacted = false
    func show(_ networks: Set<CWNetwork>, title: String) {
        print("\n\(title)")
        if networks.isEmpty { print("  No matching APs found."); return }
        for n in networks.sorted(by: {
            if $0.rssiValue != $1.rssiValue { return $0.rssiValue > $1.rssiValue }
            return ($0.wlanChannel?.channelNumber ?? 0) < ($1.wlanChannel?.channelNumber ?? 0)
        }) {
            let bssid = n.bssid ?? "(redacted)"
            if n.bssid == nil { sawRedacted = true }
            let connected = currentBSSID != nil && currentBSSID == n.bssid ? " *" : ""
            print(row([channelText(n.wlanChannel), band(n.wlanChannel), width(n.wlanChannel),
                       signalText(n.rssiValue), signalText(n.noiseMeasurement),
                       snrText(n.rssiValue, n.noiseMeasurement), bssid, strength(n.rssiValue)]) + connected)
        }
    }
    if all {
        let networks = try iface.scanForNetworks(withName: nil)
        let groups = Dictionary(grouping: networks, by: { $0.ssid ?? "(SSID unavailable)" })
        for key in groups.keys.sorted() { show(Set(groups[key] ?? []), title: key) }
    } else {
        for target in targets {
            do { show(try iface.scanForNetworks(withName: target), title: target) }
            catch { print("\n\(target): scan failed: \(error.localizedDescription)") }
        }
    }
    if sawRedacted {
        print("\nmacOS may redact BSSID under Location Services privacy controls; channel and RSSI remain useful.")
    }
    print("* = currently associated BSSID (when available)")
}
func help() {
    print("""
    wifi-scan — inspect macOS Wi-Fi using CoreWLAN
      wifi-scan                       Scan saved SSIDs
      wifi-scan scan [SSID ...]       Scan saved or one-off SSIDs
      wifi-scan scan --all            Scan all visible networks
      wifi-scan status                Show current channel, RSSI, noise and SNR
      wifi-scan watch [seconds]       Monitor current link (does not active-scan; Ctrl-C to stop)
      wifi-scan list                  List saved SSIDs
      wifi-scan add "SSID" [...]       Add SSIDs to the local list
      wifi-scan remove "SSID" [...]    Remove SSIDs from the local list
      wifi-scan help                  Show this help

    Config: \(configURL.path)
    No association changes, passwords, background agent or telemetry.
    """)
}
func run() throws {
    let args = Array(CommandLine.arguments.dropFirst())
    let command = args.first ?? "scan"
    let rest = Array(args.dropFirst())
    switch command {
    case "help", "-h", "--help": help()
    case "list":
        guard rest.isEmpty else { throw CLIError.usage("Usage: wifi-scan list") }
        let list = try loadSSIDs()
        if list.isEmpty { print("No saved SSIDs. Add one with: wifi-scan add \"SSID\"") }
        else { for name in list { print(name) } }
    case "add":
        guard !rest.isEmpty else { throw CLIError.usage("Usage: wifi-scan add \"SSID\" [...]") }
        var list = try loadSSIDs()
        for name in rest { try validSSID(name); if !list.contains(name) { list.append(name) } }
        try saveSSIDs(list)
        print("Saved \(list.count) SSID(s).")
    case "remove":
        guard !rest.isEmpty else { throw CLIError.usage("Usage: wifi-scan remove \"SSID\" [...]") }
        let list = try loadSSIDs().filter { !rest.contains($0) }
        try saveSSIDs(list)
        print("Saved \(list.count) SSID(s).")
    case "status":
        guard rest.isEmpty else { throw CLIError.usage("Usage: wifi-scan status") }
        status(try wifiInterface())
    case "watch":
        guard rest.count <= 1,
              let seconds = Int(rest.first ?? "3"), seconds >= 1, seconds <= 3600 else {
            throw CLIError.usage("Usage: wifi-scan watch [1–3600 seconds]")
        }
        while true {
            print(Date().formatted(date: .omitted, time: .standard))
            do { status(try wifiInterface()) } catch { print(error.localizedDescription) }
            Thread.sleep(forTimeInterval: Double(seconds))
        }
    case "scan":
        if rest == ["--all"] { try scan(try wifiInterface(), targets: [], all: true) }
        else {
            let targets = rest.isEmpty ? try loadSSIDs() : rest
            guard !targets.isEmpty else { throw CLIError.usage("No saved SSIDs. Run wifi-scan add \"SSID\", or wifi-scan scan --all.") }
            for name in targets { try validSSID(name) }
            try scan(try wifiInterface(), targets: targets)
        }
    default: throw CLIError.usage("Unknown command: \(command). Run wifi-scan help.")
    }
}

do { try run() }
catch {
    FileHandle.standardError.write(Data("wifi-scan: \(error.localizedDescription)\n".utf8))
    exit(1)
}
