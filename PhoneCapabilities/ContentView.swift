import SwiftUI
import UIKit
import Network

// MARK: - مراقبة نوع الاتصال

final class NetworkMonitor: ObservableObject {
    @Published var status: String = "جارٍ الفحص…"
    private let monitor = NWPathMonitor()
    private let queue = DispatchQueue(label: "NetworkMonitor")

    init() {
        monitor.pathUpdateHandler = { [weak self] path in
            let text: String
            if path.status != .satisfied {
                text = "غير متصل"
            } else if path.usesInterfaceType(.wifi) {
                text = "Wi-Fi"
            } else if path.usesInterfaceType(.cellular) {
                text = "بيانات خلوية"
            } else if path.usesInterfaceType(.wiredEthernet) {
                text = "إيثرنت"
            } else {
                text = "متصل"
            }
            DispatchQueue.main.async { self?.status = text }
        }
        monitor.start(queue: queue)
    }

    deinit { monitor.cancel() }
}

// MARK: - معلومات الجهاز

struct DeviceSpecs {
    let name: String
    let chip: String
    let display: String
}

enum DeviceInfo {
    static var modelIdentifier: String {
        var systemInfo = utsname()
        uname(&systemInfo)
        let mirror = Mirror(reflecting: systemInfo.machine)
        return mirror.children.reduce("") { identifier, element in
            guard let value = element.value as? Int8, value != 0 else { return identifier }
            return identifier + String(UnicodeScalar(UInt8(value)))
        }
    }

    static var specs: DeviceSpecs {
        switch modelIdentifier {
        case "iPhone15,3":
            return DeviceSpecs(name: "iPhone 14 Pro Max", chip: "Apple A16 Bionic", display: "6.7 بوصة • 2796×1290 • 120Hz")
        case "iPhone15,2":
            return DeviceSpecs(name: "iPhone 14 Pro", chip: "Apple A16 Bionic", display: "6.1 بوصة • 2556×1179 • 120Hz")
        case "iPhone14,8":
            return DeviceSpecs(name: "iPhone 14 Plus", chip: "Apple A15 Bionic", display: "6.7 بوصة • 2778×1284 • 60Hz")
        case "iPhone14,7":
            return DeviceSpecs(name: "iPhone 14", chip: "Apple A15 Bionic", display: "6.1 بوصة • 2532×1170 • 60Hz")
        case "iPhone15,5":
            return DeviceSpecs(name: "iPhone 15 Plus", chip: "Apple A16 Bionic", display: "6.7 بوصة • 2796×1290 • 60Hz")
        case "iPhone15,4":
            return DeviceSpecs(name: "iPhone 15", chip: "Apple A16 Bionic", display: "6.1 بوصة • 2556×1179 • 60Hz")
        case "iPhone16,2":
            return DeviceSpecs(name: "iPhone 15 Pro Max", chip: "Apple A17 Pro", display: "6.7 بوصة • 2796×1290 • 120Hz")
        case "iPhone16,1":
            return DeviceSpecs(name: "iPhone 15 Pro", chip: "Apple A17 Pro", display: "6.1 بوصة • 2556×1179 • 120Hz")
        case "iPhone17,2":
            return DeviceSpecs(name: "iPhone 16 Pro Max", chip: "Apple A18 Pro", display: "6.9 بوصة • 2868×1320 • 120Hz")
        case "iPhone17,1":
            return DeviceSpecs(name: "iPhone 16 Pro", chip: "Apple A18 Pro", display: "6.3 بوصة • 2622×1206 • 120Hz")
        case "iPhone17,4":
            return DeviceSpecs(name: "iPhone 16 Plus", chip: "Apple A18", display: "6.7 بوصة • 2796×1290 • 60Hz")
        case "iPhone17,3":
            return DeviceSpecs(name: "iPhone 16", chip: "Apple A18", display: "6.1 بوصة • 2556×1179 • 60Hz")
        default:
            return DeviceSpecs(name: UIDevice.current.model, chip: "غير معروف", display: "—")
        }
    }

    static var storage: (total: Int64, available: Int64) {
        let url = URL(fileURLWithPath: NSHomeDirectory())
        let values = try? url.resourceValues(forKeys: [
            .volumeTotalCapacityKey,
            .volumeAvailableCapacityForImportantUsageKey
        ])
        let total = Int64(values?.volumeTotalCapacity ?? 0)
        let available = values?.volumeAvailableCapacityForImportantUsage ?? 0
        return (total, available)
    }

    static func bytes(_ value: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: value, countStyle: .file)
    }

    static var batteryText: String {
        let level = UIDevice.current.batteryLevel
        guard level >= 0 else { return "غير متاح" }
        return "\(Int((level * 100).rounded()))٪"
    }

    static var batteryFraction: Double {
        max(0, Double(UIDevice.current.batteryLevel))
    }

    static var batteryStateText: String {
        switch UIDevice.current.batteryState {
        case .charging: return "يشحن الآن"
        case .full: return "مشحون بالكامل"
        case .unplugged: return "غير موصول بالشاحن"
        default: return "غير معروف"
        }
    }

    static var thermalText: String {
        switch ProcessInfo.processInfo.thermalState {
        case .nominal: return "طبيعية"
        case .fair: return "مرتفعة قليلاً"
        case .serious: return "مرتفعة"
        case .critical: return "حرجة — اترك الهاتف يبرد"
        @unknown default: return "غير معروفة"
        }
    }

    static var uptimeText: String {
        let seconds = Int(ProcessInfo.processInfo.systemUptime)
        let days = seconds / 86_400
        let hours = (seconds % 86_400) / 3_600
        let minutes = (seconds % 3_600) / 60
        if days > 0 { return "\(days) يوم و\(hours) ساعة" }
        if hours > 0 { return "\(hours) ساعة و\(minutes) دقيقة" }
        return "\(minutes) دقيقة"
    }
}

// MARK: - عناصر الواجهة

struct InfoRow: View {
    let label: String
    let value: String

    var body: some View {
        HStack {
            Text(label).foregroundStyle(.secondary)
            Spacer()
            Text(value).fontWeight(.semibold).multilineTextAlignment(.trailing)
        }
        .font(.subheadline)
    }
}

struct InfoCard<Content: View>: View {
    let title: String
    let icon: String
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Label(title, systemImage: icon)
                .font(.headline)
            content
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding()
        .background(.thinMaterial, in: RoundedRectangle(cornerRadius: 18))
    }
}

// MARK: - الشاشة الرئيسية

struct ContentView: View {
    @StateObject private var network = NetworkMonitor()
    @State private var refreshTick = 0
    @State private var benchmarkRunning = false
    @State private var benchmarkResult: String?

    private let timer = Timer.publish(every: 5, on: .main, in: .common).autoconnect()

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 16) {
                    header
                    deviceCard
                    batteryCard
                    storageCard
                    performanceCard
                    systemCard
                    noteCard
                }
                .padding()
            }
            .navigationTitle("قدرات هاتفي")
            .onAppear { UIDevice.current.isBatteryMonitoringEnabled = true }
            .onReceive(timer) { _ in refreshTick += 1 }
        }
    }

    private var header: some View {
        VStack(spacing: 6) {
            Image(systemName: "iphone.gen3")
                .font(.system(size: 54))
                .foregroundStyle(.tint)
            Text(DeviceInfo.specs.name)
                .font(.title2.bold())
            Text(DeviceInfo.specs.chip)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 8)
    }

    private var deviceCard: some View {
        InfoCard(title: "الجهاز", icon: "iphone") {
            InfoRow(label: "الطراز", value: DeviceInfo.specs.name)
            InfoRow(label: "معرّف الطراز", value: DeviceInfo.modelIdentifier)
            InfoRow(label: "المعالج", value: DeviceInfo.specs.chip)
            InfoRow(label: "الشاشة", value: DeviceInfo.specs.display)
            InfoRow(label: "نظام التشغيل",
                    value: "\(UIDevice.current.systemName) \(UIDevice.current.systemVersion)")
        }
    }

    private var batteryCard: some View {
        InfoCard(title: "البطارية", icon: "battery.75percent") {
            InfoRow(label: "مستوى الشحن", value: DeviceInfo.batteryText)
            ProgressView(value: DeviceInfo.batteryFraction)
            InfoRow(label: "الحالة", value: DeviceInfo.batteryStateText)
            InfoRow(label: "وضع الطاقة المنخفضة",
                    value: ProcessInfo.processInfo.isLowPowerModeEnabled ? "مفعّل" : "غير مفعّل")
        }
    }

    private var storageCard: some View {
        let storage = DeviceInfo.storage
        let used = max(0, storage.total - storage.available)
        let fraction = storage.total > 0 ? Double(used) / Double(storage.total) : 0
        return InfoCard(title: "التخزين", icon: "internaldrive") {
            InfoRow(label: "المساحة الكلية", value: DeviceInfo.bytes(storage.total))
            InfoRow(label: "المستخدمة", value: DeviceInfo.bytes(used))
            InfoRow(label: "المتاحة", value: DeviceInfo.bytes(storage.available))
            ProgressView(value: fraction)
        }
    }

    private var performanceCard: some View {
        InfoCard(title: "الأداء", icon: "gauge.with.dots.needle.67percent") {
            InfoRow(label: "الذاكرة العشوائية (RAM)",
                    value: DeviceInfo.bytes(Int64(ProcessInfo.processInfo.physicalMemory)))
            InfoRow(label: "أنوية المعالج",
                    value: "\(ProcessInfo.processInfo.processorCount)")
            InfoRow(label: "الأنوية النشطة",
                    value: "\(ProcessInfo.processInfo.activeProcessorCount)")
            InfoRow(label: "حرارة الجهاز", value: DeviceInfo.thermalText)

            if let benchmarkResult {
                InfoRow(label: "نتيجة اختبار المعالج", value: benchmarkResult)
            }

            Button {
                runBenchmark()
            } label: {
                if benchmarkRunning {
                    HStack { ProgressView(); Text("جارٍ الاختبار…") }
                } else {
                    Label("تشغيل اختبار أداء المعالج", systemImage: "play.fill")
                }
            }
            .buttonStyle(.borderedProminent)
            .disabled(benchmarkRunning)
        }
    }

    private var systemCard: some View {
        InfoCard(title: "النظام والاتصال", icon: "gearshape") {
            InfoRow(label: "مدة تشغيل الجهاز", value: DeviceInfo.uptimeText)
            InfoRow(label: "الاتصال الحالي", value: network.status)
            InfoRow(label: "معدل تحديث الشاشة الأقصى",
                    value: "\(UIScreen.main.maximumFramesPerSecond)Hz")
            InfoRow(label: "دقة الشاشة الفعلية",
                    value: "\(Int(UIScreen.main.nativeBounds.width))×\(Int(UIScreen.main.nativeBounds.height))")
        }
    }

    private var noteCard: some View {
        InfoCard(title: "ملاحظة عن صحة البطارية", icon: "info.circle") {
            Text("لا تسمح Apple للتطبيقات بقراءة «السعة القصوى» للبطارية، لذلك لا تظهر هنا. لرؤيتها: الإعدادات ← البطارية ← صحة البطارية والشحن.")
                .font(.subheadline)
                .foregroundStyle(.secondary)
        }
    }

    private func runBenchmark() {
        benchmarkRunning = true
        benchmarkResult = nil
        DispatchQueue.global(qos: .userInitiated).async {
            let start = CFAbsoluteTimeGetCurrent()
            var total = 0.0
            for i in 1...4_000_000 {
                total += sqrt(Double(i)) * sin(Double(i))
            }
            let elapsed = CFAbsoluteTimeGetCurrent() - start
            // منع المترجم من حذف الحساب
            if total == .infinity { print(total) }
            let rating: String
            switch elapsed {
            case ..<0.35: rating = "ممتاز"
            case ..<0.70: rating = "جيد جداً"
            case ..<1.20: rating = "جيد"
            default: rating = "بطيء — قد يكون الجهاز ساخناً"
            }
            DispatchQueue.main.async {
                benchmarkResult = String(format: "%.2f ثانية • %@", elapsed, rating)
                benchmarkRunning = false
            }
        }
    }
}

#Preview {
    ContentView()
}
