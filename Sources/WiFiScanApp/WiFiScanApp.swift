import AppKit
import CoreWLAN
import CoreLocation
import Foundation
import SwiftUI

struct LinkReading: Sendable {
    var ssid: String?
    var bssid: String?
    var channel: String = "—"
    var frequency: String = "—"
    var bandwidth: String = "—"
    var rssi: Int = 0
    var noise: Int = 0
    var txRate: Double = 0
    var problem: String?
    var menuTitle: String {
        guard problem == nil, channel != "—", rssi != 0 else { return "Wi-Fi —" }
        return "\(frequency)G ch\(channel) \(rssi)"
    }
}

struct AccessPoint: Identifiable, Sendable {
    let id = UUID()
    let frequency: String
    let channel: String
    let bandwidth: String
    let rssi: Int
    let noise: Int
    let bssid: String?
    var snr: String { snrText(rssi, noise) }
}
struct ScanGroup: Identifiable, Sendable {
    let id = UUID()
    let ssid: String
    let points: [AccessPoint]
    let error: String?
}
func readLink() -> LinkReading {
    do {
        let i = try wifiInterface()
        let c = i.wlanChannel()
        return LinkReading(ssid: i.ssid(), bssid: i.bssid(), channel: channelText(c),
                           frequency: band(c), bandwidth: width(c), rssi: i.rssiValue(),
                           noise: i.noiseMeasurement(), txRate: i.transmitRate())
    } catch { return LinkReading(problem: error.localizedDescription) }
}
func scanNetworks(_ ssids: [String], all: Bool) -> [ScanGroup] {
    func group(_ name: String, _ points: Set<CWNetwork>) -> ScanGroup {
        ScanGroup(ssid: name, points: points.sorted { $0.rssiValue > $1.rssiValue }.map {
            AccessPoint(frequency: band($0.wlanChannel), channel: channelText($0.wlanChannel),
                        bandwidth: width($0.wlanChannel), rssi: $0.rssiValue,
                        noise: $0.noiseMeasurement, bssid: $0.bssid)
        }, error: nil)
    }
    do {
        let i = try wifiInterface()
        if all {
            let networks = try i.scanForNetworks(withName: nil)
            let g = Dictionary(grouping: networks) { $0.ssid ?? "(SSID unavailable)" }
            return g.keys.sorted().map { group($0, Set(g[$0] ?? [])) }
        }
        return ssids.map { name in
            do { return group(name, try i.scanForNetworks(withName: name)) }
            catch { return ScanGroup(ssid: name, points: [], error: error.localizedDescription) }
        }
    } catch { return [ScanGroup(ssid: "Scan", points: [], error: error.localizedDescription)] }
}

enum AutoScanScope: String, CaseIterable, Identifiable {
    case saved = "Saved"
    case all = "All"
    var id: String { rawValue }
}

@MainActor final class ScannerModel: NSObject, ObservableObject, CLLocationManagerDelegate {
    @Published var link = LinkReading()
    @Published var ssids: [String] = []
    @Published var groups: [ScanGroup] = []
    @Published var scanning = false
    @Published var message: String?
    @Published var scannedAt: Date?
    @Published var newSSID = ""
    @Published private(set) var locationAuthorization: CLAuthorizationStatus = .notDetermined
    private let locationManager = CLLocationManager()
    @Published var linkRefreshInterval: Int = 3 {
        didSet {
            UserDefaults.standard.set(linkRefreshInterval, forKey: "linkRefreshInterval")
            restartLinkTimer()
        }
    }
    @Published var scanRefreshInterval: Int = 15 {
        didSet {
            UserDefaults.standard.set(scanRefreshInterval, forKey: "scanRefreshInterval")
            restartScanTimer()
        }
    }
    @Published var autoScanEnabled = false {
        didSet { restartScanTimer(immediate: autoScanEnabled) }
    }
    @Published var autoScanScope = AutoScanScope.saved {
        didSet { restartScanTimer(immediate: autoScanEnabled) }
    }
    private var linkTimer: Timer?
    private var scanTimer: Timer?
    private var popoverVisible = false

    override init() {
        super.init()
        locationManager.delegate = self
        locationAuthorization = locationManager.authorizationStatus
        linkRefreshInterval = validRefreshInterval(UserDefaults.standard.integer(forKey: "linkRefreshInterval"),
                                                    allowed: liveRefreshIntervals, fallback: 3)
        scanRefreshInterval = validRefreshInterval(UserDefaults.standard.integer(forKey: "scanRefreshInterval"),
                                                    allowed: activeScanIntervals, fallback: 15)
        reload()
        refreshLink()
        restartLinkTimer()
    }
    private func restartLinkTimer() {
        linkTimer?.invalidate()
        let seconds = TimeInterval(validRefreshInterval(linkRefreshInterval, allowed: liveRefreshIntervals, fallback: 3))
        let timer = Timer(timeInterval: seconds, repeats: true) { [weak self] _ in
            Task { @MainActor in
                // Avoid querying CoreWLAN's interface while an active scan is in progress.
                guard let self, !self.scanning else { return }
                self.refreshLink()
            }
        }
        linkTimer = timer
        RunLoop.main.add(timer, forMode: .common)
    }
    private func restartScanTimer(immediate: Bool = false) {
        scanTimer?.invalidate()
        scanTimer = nil
        guard autoScanEnabled, popoverVisible else { return }
        if immediate { autoScanTick() }
        guard autoScanEnabled, popoverVisible else { return }
        let seconds = TimeInterval(validRefreshInterval(scanRefreshInterval, allowed: activeScanIntervals, fallback: 15))
        let timer = Timer(timeInterval: seconds, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.autoScanTick() }
        }
        scanTimer = timer
        RunLoop.main.add(timer, forMode: .common)
    }
    private func autoScanTick() {
        guard autoScanEnabled, popoverVisible else { return }
        reload()
        let hasTargets = autoScanScope == .all || !ssids.isEmpty
        guard hasTargets else {
            autoScanEnabled = false
            message = "Auto Scan stopped: add saved SSIDs or choose All."
            return
        }
        guard shouldAutoScan(enabled: autoScanEnabled, visible: popoverVisible, scanning: scanning, hasTargets: hasTargets) else { return }
        scan(all: autoScanScope == .all)
    }
    func setPopoverVisible(_ visible: Bool) {
        popoverVisible = visible
        if visible {
            reload(); refreshLink()
        } else {
            // Explicit on-demand mode; closing the popover stops future active scans.
            autoScanEnabled = false
            restartScanTimer()
        }
    }
    var locationAllowed: Bool {
        locationAuthorization == .authorizedAlways
    }
    func requestLocationAccess() {
        locationAuthorization = locationManager.authorizationStatus
        switch locationAuthorization {
        case .notDetermined:
            // This runs only in response to the user's button click. Do not start
            // location updates: authorization is needed by CoreWLAN for Wi-Fi IDs.
            NSApplication.shared.activate(ignoringOtherApps: true)
            locationManager.requestWhenInUseAuthorization()
        case .denied, .restricted:
            message = "Enable Wi-Fi Scan in System Settings → Privacy & Security → Location Services."
        default:
            refreshLink()
            message = "Location access allowed. Scan again to refresh BSSID and SSID."
        }
    }
    nonisolated func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        let status = manager.authorizationStatus
        Task { @MainActor [weak self] in
            guard let self else { return }
            let previous = self.locationAuthorization
            self.locationAuthorization = status
            self.refreshLink()
            if previous != status && self.locationAllowed {
                self.message = "Location access allowed. Scan again to refresh BSSID and SSID."
            }
        }
    }
    func refreshLink() { link = readLink() }
    func reload() {
        do { ssids = try loadSSIDs() }
        catch { message = "Could not read saved SSIDs: \(error.localizedDescription)" }
    }
    func add() {
        let name = newSSID.trimmingCharacters(in: .whitespacesAndNewlines)
        do {
            try validSSID(name)
            var list = try loadSSIDs()
            if !list.contains(name) { list.append(name); try saveSSIDs(list) }
            ssids = list; newSSID = ""; message = nil
        } catch { message = error.localizedDescription }
    }
    func remove(_ name: String) {
        do { let list = try loadSSIDs().filter { $0 != name }; try saveSSIDs(list); ssids = list; message = nil }
        catch { message = error.localizedDescription }
    }
    func scan(all: Bool = false) {
        guard !scanning else { return }
        reload()
        guard all || !ssids.isEmpty else { message = "Add a saved SSID or choose Scan All."; return }
        scanning = true
        message = nil
        let targets = ssids
        Task {
            let result = await Task.detached(priority: .userInitiated) { scanNetworks(targets, all: all) }.value
            groups = result; scannedAt = Date(); scanning = false; refreshLink()
        }
    }
    func copyResults() {
        refreshLink()
        let current = formatCurrentWiFi(ssid: link.ssid, bssid: link.bssid, frequency: link.frequency, channel: link.channel, rssi: link.rssi, noise: link.noise)
        let output = groups.map { g in
            ([g.ssid] + g.points.map { p in
                "  \(p.frequency) GHz ch\(p.channel) | \(p.bandwidth) MHz | RSSI \(p.rssi) dBm | SNR \(p.snr) dB | \(p.bssid ?? "(redacted)")" + (isAssociatedAP(current: link.bssid, candidate: p.bssid) ? " [CURRENT]" : "")
            }).joined(separator: "\n")
        }.joined(separator: "\n")
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(current + "\n" + output, forType: .string)
        message = "Copied to clipboard."
    }
}

func signalColor(_ dbm: Int) -> Color {
    if dbm == 0 { return .secondary }
    if dbm >= -67 { return .green }
    if dbm >= -75 { return .orange }
    return .red
}

struct ScannerView: View {
    @ObservedObject var model: ScannerModel

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Image(systemName: "wifi").font(.title2).foregroundStyle(.tint)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Wi-Fi Scan").font(.title3.weight(.semibold))
                    Text("Live link and nearby access points").font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                Button { model.copyResults() } label: { Image(systemName: "doc.on.doc") }
                    .buttonStyle(.borderless).help("Copy current link and scan results")
                Button { NSApplication.shared.terminate(nil) } label: { Image(systemName: "power") }
                    .buttonStyle(.borderless).help("Quit Wi-Fi Scan")
            }
            currentCard
            savedSection
            HStack(spacing: 8) {
                Button { model.scan() } label: { Label("Scan Saved", systemImage: "dot.radiowaves.left.and.right") }
                    .buttonStyle(.borderedProminent).disabled(model.scanning || model.ssids.isEmpty)
                Button("Scan All") { model.scan(all: true) }.disabled(model.scanning)
                Spacer()
                if model.scanning { ProgressView().controlSize(.small); Text("Scanning…").font(.caption) }
                else if let date = model.scannedAt { Text("Scanned \(date.formatted(date: .omitted, time: .shortened))").font(.caption).foregroundStyle(.secondary) }
            }
            refreshControls
            if let message = model.message { Text(message).font(.caption).foregroundStyle(.secondary) }
            Divider()
            resultsSection
            HStack(alignment: .center) {
                Text(model.locationAllowed ? "Location access allowed. macOS may still redact Wi-Fi IDs." : "Location access is optional, for SSID/BSSID visibility only.")
                    .font(.caption2).foregroundStyle(.secondary)
                Spacer(minLength: 8)
                if !model.locationAllowed {
                    Button("Allow Location Access") { model.requestLocationAccess() }
                        .controlSize(.small)
                }
            }
        }
        .padding(16)
        .frame(width: 565, height: 620)
        .onAppear { model.setPopoverVisible(true) }
        .onDisappear { model.setPopoverVisible(false) }
    }
    private var refreshControls: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Text("Live link").font(.caption.weight(.semibold))
                Picker("Live link interval", selection: $model.linkRefreshInterval) {
                    ForEach(liveRefreshIntervals, id: \.self) { seconds in
                        Text("\(seconds)s").tag(seconds)
                    }
                }.labelsHidden().frame(width: 70).controlSize(.small)
                Spacer()
                Toggle("Auto Scan", isOn: $model.autoScanEnabled)
                    .toggleStyle(.switch).controlSize(.small)
                    .disabled(model.autoScanScope == .saved && model.ssids.isEmpty)
                Picker("Auto scan scope", selection: $model.autoScanScope) {
                    ForEach(AutoScanScope.allCases) { scope in
                        Text(scope.rawValue).tag(scope)
                    }
                }.labelsHidden().frame(width: 78).controlSize(.small)
                Picker("Auto scan interval", selection: $model.scanRefreshInterval) {
                    ForEach(activeScanIntervals, id: \.self) { seconds in
                        Text("\(seconds)s").tag(seconds)
                    }
                }.labelsHidden().frame(width: 76).controlSize(.small)
            }
            Text("Live link reads only. Auto Scan runs while this window is open; closes to stop.")
                .font(.caption2).foregroundStyle(.secondary)
        }
        .padding(9)
        .background(.quaternary.opacity(0.45), in: RoundedRectangle(cornerRadius: 8))
    }
    private var currentCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Circle().fill(signalColor(model.link.rssi)).frame(width: 9, height: 9)
                Text(model.link.ssid ?? "Current connection").font(.headline).lineLimit(1)
                Spacer()
                Text(model.link.problem ?? "Live · every \(model.linkRefreshInterval)s").font(.caption).foregroundStyle(.secondary)
            }
            HStack(spacing: 12) {
                metric("Band", model.link.frequency + " GHz")
                metric("Channel", model.link.channel)
                metric("RSSI", signalText(model.link.rssi) + " dBm", color: signalColor(model.link.rssi))
                metric("SNR", snrText(model.link.rssi, model.link.noise) + " dB")
                metric("Width", model.link.bandwidth + " MHz")
            }
            HStack {
                Text("BSSID").foregroundStyle(.secondary)
                Text(model.link.bssid ?? "(redacted)").fontWeight(.semibold).textSelection(.enabled)
                Spacer()
                Text("Noise \(signalText(model.link.noise)) dBm · Tx \(Int(model.link.txRate)) Mbps").foregroundStyle(.secondary)
            }.font(.caption.monospacedDigit())
        }
        .padding(12)
        .background(.quaternary.opacity(0.55), in: RoundedRectangle(cornerRadius: 10))
    }
    private func metric(_ title: String, _ value: String, color: Color = .primary) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title).font(.caption2).foregroundStyle(.secondary)
            Text(value).font(.system(.body, design: .monospaced).weight(.semibold)).foregroundStyle(color).lineLimit(1)
        }.frame(maxWidth: .infinity, alignment: .leading)
    }
    private var savedSection: some View {
        VStack(alignment: .leading, spacing: 7) {
            Text("Saved SSIDs").font(.subheadline.weight(.semibold))
            HStack {
                TextField("Enter SSID", text: $model.newSSID).textFieldStyle(.roundedBorder)
                    .onSubmit { model.add() }
                Button("Add") { model.add() }.disabled(model.newSSID.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
            if model.ssids.isEmpty { Text("No saved networks yet.").font(.caption).foregroundStyle(.secondary) }
            else {
                ScrollView {
                    VStack(spacing: 4) {
                        ForEach(model.ssids, id: \.self) { name in
                            HStack {
                                Image(systemName: "network").foregroundStyle(.secondary)
                                Text(name).lineLimit(1)
                                Spacer()
                                Button { model.remove(name) } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary) }
                                    .buttonStyle(.borderless).help("Remove \(name)")
                            }.padding(.horizontal, 6)
                        }
                    }
                }.frame(maxHeight: 66)
            }
        }
    }
    private var resultsSection: some View {
        VStack(alignment: .leading, spacing: 4) {
            if model.groups.isEmpty {
                VStack(spacing: 8) {
                    Image(systemName: "antenna.radiowaves.left.and.right").font(.title).foregroundStyle(.secondary)
                    Text("Scan for access points").font(.headline)
                    Text("Select a saved SSID list or scan all visible networks.").font(.caption).foregroundStyle(.secondary)
                }.frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                HStack(spacing: 8) {
                    column("Band", 51); column("CH", 32); column("MHz", 41); column("RSSI", 65)
                    column("Noise", 54); column("SNR", 40)
                    Text("BSSID").frame(maxWidth: .infinity, alignment: .leading)
                }.font(.caption2.weight(.semibold)).foregroundStyle(.secondary).padding(.horizontal, 4)
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 6) {
                        ForEach(model.groups) { group in
                            Text(group.ssid).font(.subheadline.weight(.semibold)).padding(.top, 5)
                            if let error = group.error { Text(error).font(.caption).foregroundStyle(.red) }
                            else if group.points.isEmpty { Text("No APs found").font(.caption).foregroundStyle(.secondary) }
                            ForEach(group.points) { p in
                                let isCurrent = isAssociatedAP(current: model.link.bssid, candidate: p.bssid)
                                HStack(spacing: 8) {
                                    column(p.frequency + "G", 51)
                                    column(p.channel, 32)
                                    column(p.bandwidth, 41)
                                    HStack(spacing: 4) {
                                        Circle().fill(signalColor(p.rssi)).frame(width: 7, height: 7)
                                        Text(signalText(p.rssi))
                                    }.foregroundStyle(signalColor(p.rssi)).frame(width: 65, alignment: .leading)
                                    column(signalText(p.noise), 54); column(p.snr, 40)
                                    HStack(spacing: 5) {
                                        Text(p.bssid ?? "Redacted").lineLimit(1)
                                        if isCurrent { Image(systemName: "checkmark.circle.fill").foregroundStyle(Color.accentColor).help("Currently associated AP") }
                                        Spacer(minLength: 0)
                                    }.frame(maxWidth: .infinity, alignment: .leading)
                                }.font(.system(.caption, design: .monospaced)).padding(4)
                                .background(isCurrent ? Color.accentColor.opacity(0.18) : Color.secondary.opacity(0.07), in: RoundedRectangle(cornerRadius: 4))
                                .accessibilityLabel(isCurrent ? "Current access point, \(p.bssid ?? "")" : "Access point, \(p.bssid ?? "redacted")")
                            }
                        }
                    }
                }
            }
        }.frame(maxHeight: .infinity)
    }
    private func column(_ label: String, _ width: CGFloat) -> some View {
        Text(label).lineLimit(1).frame(width: width, alignment: .leading)
    }
}

@main @MainActor struct WiFiScanApp: App {
    @StateObject private var model = ScannerModel()
    var body: some Scene {
        MenuBarExtra {
            ScannerView(model: model)
        } label: {
            Label(model.link.menuTitle, systemImage: "wifi")
                .monospacedDigit()
        }.menuBarExtraStyle(.window)
    }
}
