import Foundation
import UIKit
import Network
import UserNotifications

struct LiveSample: Identifiable {
    let id = UUID()
    let date: Date
    let cpu: Double
    let ramPercent: Double
}

struct BatterySample: Codable, Identifiable {
    var id: Date { date }
    let date: Date
    let level: Double
}

final class SystemMonitor: ObservableObject {
    @Published var cpuPercent: Double = 0
    @Published var cpuPerCore: [Double] = []
    @Published var ramUsed: UInt64 = 0
    @Published var ramFree: UInt64 = 0
    @Published var ramCompressed: UInt64 = 0
    @Published var availableForApp: UInt64 = 0
    @Published var batteryLevel: Double = 0
    @Published var batteryState: UIDevice.BatteryState = .unknown
    @Published var thermal: ProcessInfo.ThermalState = .nominal
    @Published var networkStatus: String = "جارٍ الفحص…"
    @Published var localIP: String = "—"
    @Published var history: [LiveSample] = []
    @Published var batteryHistory: [BatterySample] = []
    @Published var lightweightMode: Bool = UserDefaults.standard.bool(forKey: "lightweightMode") {
        didSet {
            UserDefaults.standard.set(lightweightMode, forKey: "lightweightMode")
            restartTimerIfNeeded()
        }
    }
    @Published var autoPurgeOnPressure: Bool = UserDefaults.standard.bool(forKey: "autoPurge") {
        didSet { UserDefaults.standard.set(autoPurgeOnPressure, forKey: "autoPurge") }
    }

    let ramTotal: UInt64 = ProcessInfo.processInfo.physicalMemory
    var ramPercent: Double {
        ramTotal > 0 ? Double(ramUsed) / Double(ramTotal) * 100 : 0
    }

    private var timer: Timer?
    private var prevCPUTicks: [(total: UInt64, idle: UInt64)] = []
    private let pathMonitor = NWPathMonitor()
    private var thermalObserver: NSObjectProtocol?
    private var memoryPressureSource: DispatchSourceMemoryPressure?
    private var lastChargingHeatNotification: Date?

    init() {
        UIDevice.current.isBatteryMonitoringEnabled = true
        loadBatteryHistory()
        startNetworkMonitor()
        observeThermal()
        observeMemoryPressure()
        refresh()
    }

    deinit {
        timer?.invalidate()
        pathMonitor.cancel()
        if let thermalObserver { NotificationCenter.default.removeObserver(thermalObserver) }
    }

    func start() {
        guard timer == nil else { return }
        let interval = lightweightMode ? 10.0 : 2.0
        timer = Timer.scheduledTimer(withTimeInterval: interval, repeats: true) { [weak self] _ in
            self?.refresh()
        }
    }

    private func restartTimerIfNeeded() {
        guard timer != nil else { return }
        stop()
        start()
    }

    func stop() {
        timer?.invalidate()
        timer = nil
    }

    func refresh() {
        cpuPercent = readCPUUsage()
        readMemory()
        batteryLevel = max(0, Double(UIDevice.current.batteryLevel))
        batteryState = UIDevice.current.batteryState
        thermal = ProcessInfo.processInfo.thermalState
        localIP = Self.localIPAddress() ?? "—"
        history.append(LiveSample(date: Date(), cpu: cpuPercent, ramPercent: ramPercent))
        if history.count > 90 { history.removeFirst(history.count - 90) }
        recordBatterySampleIfNeeded()
        checkChargingHeat()
    }

    private func checkChargingHeat() {
        let charging = batteryState == .charging || batteryState == .full
        guard charging, thermal != .nominal else { return }
        if let last = lastChargingHeatNotification,
           Date().timeIntervalSince(last) < 1800 { return }
        lastChargingHeatNotification = Date()
        DiagnosticsLog.shared.add("سخونة أثناء الشحن",
                                  "الحرارة \(thermal.arabicName) والجهاز موصول بالشاحن — شحن \(Fmt.percent(batteryLevel * 100))")
        let content = UNMutableNotificationContent()
        content.title = "الجهاز يسخن أثناء الشحن"
        content.body = "حرارة الهاتف \(thermal.arabicName) وهو يشحن. شيل الكفر، وخفف الاستخدام الثقيل أو الشحن اللاسلكي لحد ما يبرد."
        content.sound = .default
        UNUserNotificationCenter.current().add(
            UNNotificationRequest(identifier: "charging-heat-\(Date().timeIntervalSince1970)",
                                  content: content, trigger: nil))
    }

    private func observeMemoryPressure() {
        let source = DispatchSource.makeMemoryPressureSource(
            eventMask: [.warning, .critical], queue: .main)
        source.setEventHandler { [weak self] in
            guard let self else { return }
            let event = source.data
            DiagnosticsLog.shared.add(
                "ضغط ذاكرة",
                event.contains(.critical) ? "ضغط حرج على الذاكرة" : "تحذير ضغط ذاكرة")
            if self.autoPurgeOnPressure && event.contains(.critical) {
                DispatchQueue.global(qos: .utility).async {
                    Self.purgeMemoryCache()
                }
            }
        }
        source.resume()
        memoryPressureSource = source
    }

    static func purgeMemoryCache() {
        var blocks: [UnsafeMutableRawPointer] = []
        let chunk = 64 * 1024 * 1024
        for _ in 0..<16 {
            if os_proc_available_memory() < 350 * 1024 * 1024 { break }
            guard let block = malloc(chunk) else { break }
            memset(block, 0x5A, chunk)
            blocks.append(block)
        }
        Thread.sleep(forTimeInterval: 0.6)
        for block in blocks { free(block) }
        URLCache.shared.removeAllCachedResponses()
    }

    // MARK: CPU

    private func readCPUUsage() -> Double {
        var numCPUs: natural_t = 0
        var cpuInfo: processor_info_array_t?
        var numCpuInfo: mach_msg_type_number_t = 0
        let result = host_processor_info(mach_host_self(), PROCESSOR_CPU_LOAD_INFO,
                                         &numCPUs, &cpuInfo, &numCpuInfo)
        guard result == KERN_SUCCESS, let cpuInfo else { return cpuPercent }
        defer {
            vm_deallocate(mach_task_self_,
                          vm_address_t(bitPattern: cpuInfo),
                          vm_size_t(numCpuInfo) * vm_size_t(MemoryLayout<integer_t>.size))
        }

        var ticks: [(total: UInt64, idle: UInt64)] = []
        for i in 0..<Int(numCPUs) {
            let base = Int(CPU_STATE_MAX) * i
            let user = UInt64(UInt32(bitPattern: cpuInfo[base + Int(CPU_STATE_USER)]))
            let system = UInt64(UInt32(bitPattern: cpuInfo[base + Int(CPU_STATE_SYSTEM)]))
            let idle = UInt64(UInt32(bitPattern: cpuInfo[base + Int(CPU_STATE_IDLE)]))
            let nice = UInt64(UInt32(bitPattern: cpuInfo[base + Int(CPU_STATE_NICE)]))
            ticks.append((user + system + idle + nice, idle))
        }

        defer { prevCPUTicks = ticks }
        guard prevCPUTicks.count == ticks.count else { return cpuPercent }

        var perCore: [Double] = []
        var totalDiff: UInt64 = 0
        var idleDiff: UInt64 = 0
        for i in ticks.indices {
            let t = ticks[i].total &- prevCPUTicks[i].total
            let idl = ticks[i].idle &- prevCPUTicks[i].idle
            totalDiff += t
            idleDiff += idl
            perCore.append(t > 0 ? Double(t - idl) / Double(t) * 100 : 0)
        }
        cpuPerCore = perCore
        guard totalDiff > 0 else { return cpuPercent }
        return Double(totalDiff - idleDiff) / Double(totalDiff) * 100
    }

    // MARK: Memory

    private func readMemory() {
        var stats = vm_statistics64()
        var count = mach_msg_type_number_t(MemoryLayout<vm_statistics64>.size / MemoryLayout<integer_t>.size)
        let result = withUnsafeMutablePointer(to: &stats) { pointer in
            pointer.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { rebound in
                host_statistics64(mach_host_self(), HOST_VM_INFO64, rebound, &count)
            }
        }
        if result == KERN_SUCCESS {
            let page = UInt64(vm_kernel_page_size)
            let active = UInt64(stats.active_count) * page
            let wire = UInt64(stats.wire_count) * page
            ramCompressed = UInt64(stats.compressor_page_count) * page
            ramFree = (UInt64(stats.free_count) + UInt64(stats.inactive_count)) * page
            ramUsed = active + wire + ramCompressed
        }
        availableForApp = UInt64(max(0, os_proc_available_memory()))
    }

    // MARK: Network

    private func startNetworkMonitor() {
        pathMonitor.pathUpdateHandler = { [weak self] path in
            let text: String
            if path.status != .satisfied {
                text = "غير متصل"
            } else if path.usesInterfaceType(.wifi) {
                text = "Wi-Fi"
            } else if path.usesInterfaceType(.cellular) {
                text = "بيانات خلوية"
            } else {
                text = "متصل"
            }
            DispatchQueue.main.async { self?.networkStatus = text }
        }
        pathMonitor.start(queue: DispatchQueue(label: "net.monitor"))
    }

    static func localIPAddress() -> String? {
        var address: String?
        var ifaddr: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&ifaddr) == 0, let first = ifaddr else { return nil }
        defer { freeifaddrs(ifaddr) }
        var pointer: UnsafeMutablePointer<ifaddrs>? = first
        while let current = pointer {
            let interface = current.pointee
            if interface.ifa_addr.pointee.sa_family == UInt8(AF_INET) {
                let name = String(cString: interface.ifa_name)
                if name == "en0" || name == "pdp_ip0" {
                    var hostname = [CChar](repeating: 0, count: Int(NI_MAXHOST))
                    getnameinfo(interface.ifa_addr, socklen_t(interface.ifa_addr.pointee.sa_len),
                                &hostname, socklen_t(hostname.count), nil, 0, NI_NUMERICHOST)
                    address = String(cString: hostname)
                    if name == "en0" { break }
                }
            }
            pointer = interface.ifa_next
        }
        return address
    }

    // MARK: Thermal warnings

    private func observeThermal() {
        thermalObserver = NotificationCenter.default.addObserver(
            forName: ProcessInfo.thermalStateDidChangeNotification,
            object: nil, queue: .main
        ) { [weak self] _ in
            guard let self else { return }
            self.thermal = ProcessInfo.processInfo.thermalState
            if self.thermal == .serious || self.thermal == .critical {
                self.sendThermalWarning()
            }
        }
    }

    func requestNotificationPermission() {
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { _, _ in }
    }

    private func sendThermalWarning() {
        let content = UNMutableNotificationContent()
        content.title = "تحذير حرارة الجهاز"
        content.body = "حرارة الهاتف مرتفعة، والأداء قد ينخفض مؤقتاً لحماية الجهاز. اتركه يبرد قليلاً."
        content.sound = .default
        let request = UNNotificationRequest(identifier: "thermal-\(Date().timeIntervalSince1970)",
                                            content: content, trigger: nil)
        UNUserNotificationCenter.current().add(request)
    }

    // MARK: Battery history

    private func loadBatteryHistory() {
        guard let data = UserDefaults.standard.data(forKey: "batteryHistory"),
              let decoded = try? JSONDecoder().decode([BatterySample].self, from: data) else { return }
        batteryHistory = decoded
    }

    private func recordBatterySampleIfNeeded() {
        guard batteryLevel > 0 else { return }
        let now = Date()
        if let last = batteryHistory.last,
           now.timeIntervalSince(last.date) < 300,
           abs(last.level - batteryLevel) < 0.01 {
            return
        }
        batteryHistory.append(BatterySample(date: now, level: batteryLevel))
        batteryHistory = batteryHistory.filter { now.timeIntervalSince($0.date) < 7 * 86_400 }
        if let data = try? JSONEncoder().encode(batteryHistory) {
            UserDefaults.standard.set(data, forKey: "batteryHistory")
        }
    }

    /// Estimated drain in percent per hour from recorded samples (not charging).
    var estimatedDrainPerHour: Double? {
        let samples = batteryHistory.filter { Date().timeIntervalSince($0.date) < 86_400 }
        guard let first = samples.first, let last = samples.last,
              last.date.timeIntervalSince(first.date) > 1800,
              first.level > last.level else { return nil }
        let hours = last.date.timeIntervalSince(first.date) / 3600
        return (first.level - last.level) * 100 / hours
    }
}

// MARK: - Formatting helpers

enum Fmt {
    static func bytes(_ value: UInt64) -> String {
        ByteCountFormatter.string(fromByteCount: Int64(value), countStyle: .memory)
    }
    static func bytes(_ value: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: value, countStyle: .file)
    }
    static func percent(_ value: Double) -> String {
        "\(Int(value.rounded()))٪"
    }
}

extension ProcessInfo.ThermalState {
    var arabicName: String {
        switch self {
        case .nominal: return "طبيعية"
        case .fair: return "مرتفعة قليلاً"
        case .serious: return "مرتفعة — الأداء ينخفض"
        case .critical: return "حرجة — اترك الهاتف يبرد"
        @unknown default: return "غير معروفة"
        }
    }
    var isWarning: Bool { self == .serious || self == .critical }
}
