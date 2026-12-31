import SwiftUI
import UIKit
import Charts
import AVFoundation
import LocalAuthentication

// MARK: - Device identity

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
        case "iPhone15,3": return DeviceSpecs(name: "iPhone 14 Pro Max", chip: "Apple A16 Bionic", display: "6.7\" • 2796×1290 • 120Hz")
        case "iPhone15,2": return DeviceSpecs(name: "iPhone 14 Pro", chip: "Apple A16 Bionic", display: "6.1\" • 2556×1179 • 120Hz")
        case "iPhone14,8": return DeviceSpecs(name: "iPhone 14 Plus", chip: "Apple A15 Bionic", display: "6.7\" • 2778×1284 • 60Hz")
        case "iPhone14,7": return DeviceSpecs(name: "iPhone 14", chip: "Apple A15 Bionic", display: "6.1\" • 2532×1170 • 60Hz")
        case "iPhone15,5": return DeviceSpecs(name: "iPhone 15 Plus", chip: "Apple A16 Bionic", display: "6.7\" • 2796×1290 • 60Hz")
        case "iPhone15,4": return DeviceSpecs(name: "iPhone 15", chip: "Apple A16 Bionic", display: "6.1\" • 2556×1179 • 60Hz")
        case "iPhone16,2": return DeviceSpecs(name: "iPhone 15 Pro Max", chip: "Apple A17 Pro", display: "6.7\" • 2796×1290 • 120Hz")
        case "iPhone16,1": return DeviceSpecs(name: "iPhone 15 Pro", chip: "Apple A17 Pro", display: "6.1\" • 2556×1179 • 120Hz")
        case "iPhone17,2": return DeviceSpecs(name: "iPhone 16 Pro Max", chip: "Apple A18 Pro", display: "6.9\" • 2868×1320 • 120Hz")
        case "iPhone17,1": return DeviceSpecs(name: "iPhone 16 Pro", chip: "Apple A18 Pro", display: "6.3\" • 2622×1206 • 120Hz")
        case "iPhone17,4": return DeviceSpecs(name: "iPhone 16 Plus", chip: "Apple A18", display: "6.7\" • 2796×1290 • 60Hz")
        case "iPhone17,3": return DeviceSpecs(name: "iPhone 16", chip: "Apple A18", display: "6.1\" • 2556×1179 • 60Hz")
        default: return DeviceSpecs(name: UIDevice.current.model, chip: "—", display: "—")
        }
    }

    static var storage: (total: Int64, available: Int64) {
        let url = URL(fileURLWithPath: NSHomeDirectory())
        let values = try? url.resourceValues(forKeys: [
            .volumeTotalCapacityKey,
            .volumeAvailableCapacityForImportantUsageKey
        ])
        return (Int64(values?.volumeTotalCapacity ?? 0),
                values?.volumeAvailableCapacityForImportantUsage ?? 0)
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

// MARK: - Root

struct ContentView: View {
    @StateObject private var monitor = SystemMonitor()
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        TabView {
            NavigationStack { DashboardView() }
                .tabItem { Label("الرئيسية", systemImage: "waveform.path.ecg") }
            NavigationStack { BenchmarkView() }
                .tabItem { Label("الأداء", systemImage: "gauge.with.dots.needle.100percent") }
            NavigationStack { CleanupView() }
                .tabItem { Label("التنظيف", systemImage: "sparkles") }
            NavigationStack { BatteryView() }
                .tabItem { Label("البطارية", systemImage: "battery.75percent") }
            NavigationStack { MoreView() }
                .tabItem { Label("فحوصات", systemImage: "stethoscope") }
        }
        .environmentObject(monitor)
        .onAppear { monitor.start() }
        .onChange(of: scenePhase) { phase in
            if phase == .background {
                monitor.stop()
                BackgroundRefresh.schedule()
            } else if phase == .active {
                monitor.start()
            }
        }
    }
}

// MARK: - Dashboard

struct DashboardView: View {
    @EnvironmentObject var monitor: SystemMonitor

    private var healthScore: Int {
        var score = 100.0
        let storage = DeviceInfo.storage
        if storage.total > 0 {
            let freeRatio = Double(storage.available) / Double(storage.total)
            if freeRatio < 0.05 { score -= 30 }
            else if freeRatio < 0.10 { score -= 18 }
            else if freeRatio < 0.20 { score -= 8 }
        }
        switch monitor.thermal {
        case .fair: score -= 8
        case .serious: score -= 25
        case .critical: score -= 45
        default: break
        }
        if monitor.batteryLevel < 0.15 && monitor.batteryState == .unplugged { score -= 10 }
        if monitor.cpuPercent > 85 { score -= 10 }
        return max(0, Int(score.rounded()))
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 16) {
                header
                if monitor.thermal.isWarning { thermalWarning }
                gauges
                liveChart
                coresCard
                systemCard
            }
            .padding()
        }
        .navigationTitle("قدرات هاتفي")
    }

    private var header: some View {
        HStack(spacing: 16) {
            ZStack {
                Circle()
                    .stroke(Color.secondary.opacity(0.2), lineWidth: 10)
                Circle()
                    .trim(from: 0, to: Double(healthScore) / 100)
                    .stroke(healthScore > 75 ? Color.green : (healthScore > 50 ? Color.orange : Color.red),
                            style: StrokeStyle(lineWidth: 10, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                VStack(spacing: 0) {
                    Text("\(healthScore)").font(.title.bold())
                    Text("صحة الجهاز").font(.caption2).foregroundStyle(.secondary)
                }
            }
            .frame(width: 96, height: 96)

            VStack(alignment: .leading, spacing: 4) {
                Text(DeviceInfo.specs.name).font(.title3.bold())
                Text(DeviceInfo.specs.chip).foregroundStyle(.secondary)
                Text("\(UIDevice.current.systemName) \(UIDevice.current.systemVersion)")
                    .font(.subheadline).foregroundStyle(.secondary)
                Text(healthSummary).font(.footnote)
            }
            Spacer()
        }
        .padding()
        .background(.thinMaterial, in: RoundedRectangle(cornerRadius: 20))
    }

    private var healthSummary: String {
        switch healthScore {
        case 90...: return "جهازك بحالة ممتازة."
        case 75..<90: return "حالة منيحة، في شوية ملاحظات بسيطة."
        case 50..<75: return "في ضغط على الجهاز — شوف التنبيهات تحت."
        default: return "الجهاز مضغوط. برّده وفرّغ مساحة."
        }
    }

    private var thermalWarning: some View {
        HStack(spacing: 12) {
            Image(systemName: "thermometer.high")
                .font(.title2)
                .foregroundStyle(.red)
            VStack(alignment: .leading, spacing: 2) {
                Text("حرارة الجهاز \(monitor.thermal.arabicName)").font(.headline)
                Text("iOS بيخفّض سرعة المعالج هلا لحماية الجهاز، فطبيعي تحسّه أبطأ. شيل الكفر، وقّف الشحن اللاسلكي والألعاب شوي، وخلّيه يبرد.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        }
        .padding()
        .background(Color.red.opacity(0.12), in: RoundedRectangle(cornerRadius: 20))
    }

    private var gauges: some View {
        HStack(spacing: 12) {
            gaugeCard(title: "المعالج", value: monitor.cpuPercent,
                      label: Fmt.percent(monitor.cpuPercent), icon: "cpu")
            gaugeCard(title: "الذاكرة", value: monitor.ramPercent,
                      label: Fmt.bytes(monitor.ramUsed), icon: "memorychip")
            gaugeCard(title: "البطارية", value: monitor.batteryLevel * 100,
                      label: Fmt.percent(monitor.batteryLevel * 100), icon: "battery.75percent")
        }
    }

    private func gaugeCard(title: String, value: Double, label: String, icon: String) -> some View {
        VStack(spacing: 8) {
            Gauge(value: min(100, max(0, value)), in: 0...100) {
                Image(systemName: icon)
            } currentValueLabel: {
                Text(Fmt.percent(value)).font(.caption.bold())
            }
            .gaugeStyle(.accessoryCircular)
            .tint(value > 85 ? .red : (value > 65 ? .orange : .green))
            Text(title).font(.caption).foregroundStyle(.secondary)
            Text(label).font(.caption2).foregroundStyle(.secondary).lineLimit(1)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 12)
        .background(.thinMaterial, in: RoundedRectangle(cornerRadius: 20))
    }

    private var liveChart: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label("المراقبة المباشرة", systemImage: "chart.xyaxis.line").font(.headline)
            Chart(monitor.history) { sample in
                LineMark(x: .value("الوقت", sample.date),
                         y: .value("النسبة", sample.cpu),
                         series: .value("المؤشر", "المعالج"))
                    .foregroundStyle(.blue)
                LineMark(x: .value("الوقت", sample.date),
                         y: .value("النسبة", sample.ramPercent),
                         series: .value("المؤشر", "الذاكرة"))
                    .foregroundStyle(.purple)
            }
            .chartYScale(domain: 0...100)
            .chartLegend(position: .bottom)
            .frame(height: 160)
            Text("التحديث كل ثانيتين والتطبيق مفتوح بس، عشان ما يستهلك بطارية بالخلفية.")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .padding()
        .background(.thinMaterial, in: RoundedRectangle(cornerRadius: 20))
    }

    private var coresCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            Label("أنوية المعالج", systemImage: "cpu.fill").font(.headline)
            if monitor.cpuPerCore.isEmpty {
                Text("جارٍ القياس…").font(.footnote).foregroundStyle(.secondary)
            } else {
                ForEach(Array(monitor.cpuPerCore.enumerated()), id: \.offset) { index, value in
                    HStack(spacing: 10) {
                        Text("نواة \(index + 1)")
                            .font(.caption)
                            .frame(width: 52, alignment: .leading)
                        ProgressView(value: min(100, value) / 100)
                            .tint(value > 85 ? .red : .blue)
                        Text(Fmt.percent(value))
                            .font(.caption.bold())
                            .frame(width: 44, alignment: .trailing)
                    }
                }
            }
        }
        .padding()
        .background(.thinMaterial, in: RoundedRectangle(cornerRadius: 20))
    }

    private var systemCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            Label("النظام والاتصال", systemImage: "gearshape").font(.headline)
            infoRow("حرارة الجهاز", monitor.thermal.arabicName)
            infoRow("الاتصال", monitor.networkStatus)
            infoRow("عنوان IP المحلي", monitor.localIP)
            infoRow("مدة تشغيل الجهاز", DeviceInfo.uptimeText)
            infoRow("الشاشة", DeviceInfo.specs.display)
            infoRow("معدل التحديث الأقصى", "\(UIScreen.main.maximumFramesPerSecond)Hz")
            infoRow("الذاكرة المتاحة لهالتطبيق", Fmt.bytes(monitor.availableForApp))
        }
        .padding()
        .background(.thinMaterial, in: RoundedRectangle(cornerRadius: 20))
    }

    private func infoRow(_ label: String, _ value: String) -> some View {
        HStack {
            Text(label).foregroundStyle(.secondary)
            Spacer()
            Text(value).fontWeight(.semibold).multilineTextAlignment(.trailing)
        }
        .font(.subheadline)
    }
}

// MARK: - Battery

struct BatteryView: View {
    @EnvironmentObject var monitor: SystemMonitor

    private var stateText: String {
        switch monitor.batteryState {
        case .charging: return "يشحن الآن"
        case .full: return "مشحون بالكامل"
        case .unplugged: return "على البطارية"
        default: return "غير معروف"
        }
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 16) {
                VStack(spacing: 8) {
                    Image(systemName: monitor.batteryState == .charging ? "battery.100percent.bolt" : "battery.75percent")
                        .font(.system(size: 54))
                        .foregroundStyle(monitor.batteryLevel < 0.2 ? .red : .green)
                    Text(Fmt.percent(monitor.batteryLevel * 100))
                        .font(.system(size: 48, weight: .bold, design: .rounded))
                    Text(stateText).foregroundStyle(.secondary)
                    ProgressView(value: monitor.batteryLevel)
                }
                .padding()
                .background(.thinMaterial, in: RoundedRectangle(cornerRadius: 20))

                VStack(alignment: .leading, spacing: 12) {
                    Label("تحليل الاستهلاك", systemImage: "chart.bar").font(.headline)
                    if let drain = monitor.estimatedDrainPerHour {
                        infoRow("معدل النزيف التقديري", String(format: "%.1f٪ بالساعة", drain))
                        if drain > 0 {
                            infoRow("وقت متبقٍ تقديرياً",
                                    String(format: "%.1f ساعة", monitor.batteryLevel * 100 / drain))
                        }
                    } else {
                        Text("لسه بجمع بيانات. افتح التطبيق بين فترة وفترة، وبعد كم ساعة بيصير عندي معدل نزيف بطاريتك الحقيقي حسب استخدامك.")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                    infoRow("وضع الطاقة المنخفضة",
                            ProcessInfo.processInfo.isLowPowerModeEnabled ? "مفعّل" : "غير مفعّل")
                    infoRow("حرارة الجهاز", monitor.thermal.arabicName)
                }
                .padding()
                .background(.thinMaterial, in: RoundedRectangle(cornerRadius: 20))

                if monitor.batteryHistory.count > 1 {
                    VStack(alignment: .leading, spacing: 8) {
                        Label("سجل البطارية", systemImage: "clock.arrow.circlepath").font(.headline)
                        Chart(monitor.batteryHistory) { sample in
                            LineMark(x: .value("الوقت", sample.date),
                                     y: .value("الشحن", sample.level * 100))
                                .foregroundStyle(.green)
                            AreaMark(x: .value("الوقت", sample.date),
                                     y: .value("الشحن", sample.level * 100))
                                .foregroundStyle(Color.green.opacity(0.15))
                        }
                        .chartYScale(domain: 0...100)
                        .frame(height: 160)
                    }
                    .padding()
                    .background(.thinMaterial, in: RoundedRectangle(cornerRadius: 20))
                }

                VStack(alignment: .leading, spacing: 12) {
                    Label("تنبيهات الحرارة", systemImage: "bell.badge").font(.headline)
                    Text("فعّل الإشعارات وببعتلك تحذير إذا حرارة الجهاز وصلت لمرحلة بتخفّض الأداء، طالما التطبيق شغّال أو بالخلفية القريبة. iOS ما بيسمح لأي تطبيق يراقب النظام باستمرار بالخلفية — هاد بيحمي بطاريتك أصلاً.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                    Button {
                        monitor.requestNotificationPermission()
                    } label: {
                        Label("تفعيل تحذيرات الحرارة", systemImage: "bell")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)
                }
                .padding()
                .background(.thinMaterial, in: RoundedRectangle(cornerRadius: 20))

                CarPlayCard()
                EventLogCard()

                VStack(alignment: .leading, spacing: 12) {
                    Label("الوضع الخفيف والخلفية", systemImage: "leaf").font(.headline)
                    Toggle("وضع خفيف جداً (تحديث كل ١٠ ثواني)", isOn: $monitor.lightweightMode)
                    Toggle("تنظيف ذاكرة تلقائي عند ضغط حرج", isOn: $monitor.autoPurgeOnPressure)
                    Text("التطبيق ما بيضل شغّال بالخلفية باستمرار — iOS بيوقّف التطبيقات بالخلفية عشان يحمي البطارية، وأي تطبيق بيدّعي غير هيك يا بيكذب يا بيستنزف بطاريتك. بدل هيك: فحص خلفي خفيف بيجدوله النظام كل فترة ليفحص الحرارة والشحن ويحذّرك إذا سخن، ومراقبة مباشرة وانت فاتح التطبيق.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
                .padding()
                .background(.thinMaterial, in: RoundedRectangle(cornerRadius: 20))

                Text("ملاحظة صريحة: «صحة البطارية / السعة القصوى» وأكثر التطبيقات استهلاكاً للبطارية معلومات نظام، وApple ما بتسمح لأي تطبيق يقرأها. بتلاقيها بالإعدادات ← البطارية، وزر فتحها موجود بتبويب التنظيف.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
            .padding()
        }
        .navigationTitle("البطارية")
    }

    private func infoRow(_ label: String, _ value: String) -> some View {
        HStack {
            Text(label).foregroundStyle(.secondary)
            Spacer()
            Text(value).fontWeight(.semibold)
        }
        .font(.subheadline)
    }
}

// MARK: - Checks / More

struct MoreView: View {
    @State private var torchOn = false
    @State private var screenTestColor: Color?
    @State private var brightness = Double(UIScreen.main.brightness)

    private var faceIDAvailable: Bool {
        var error: NSError?
        let context = LAContext()
        let can = context.canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: &error)
        return can && context.biometryType == .faceID
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 16) {
                VStack(alignment: .leading, spacing: 12) {
                    Label("فحوصات سريعة", systemImage: "stethoscope").font(.headline)

                    Button {
                        toggleTorch()
                    } label: {
                        Label(torchOn ? "إطفاء الفلاش" : "تشغيل الفلاش", systemImage: "flashlight.on.fill")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.bordered)

                    Button {
                        UIImpactFeedbackGenerator(style: .heavy).impactOccurred()
                    } label: {
                        Label("اختبار الاهتزاز", systemImage: "iphone.radiowaves.left.and.right")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.bordered)

                    Button {
                        AudioServicesPlaySystemSound(1005)
                    } label: {
                        Label("اختبار الصوت", systemImage: "speaker.wave.2.fill")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.bordered)

                    HStack {
                        Text("فحص الشاشة (بكسلات ميتة)").font(.subheadline)
                        Spacer()
                        ForEach([Color.white, .black, .red, .green, .blue], id: \.self) { color in
                            Button {
                                screenTestColor = color
                            } label: {
                                Circle().fill(color).frame(width: 30, height: 30)
                                    .overlay(Circle().stroke(Color.secondary, lineWidth: 1))
                            }
                        }
                    }

                    VStack(alignment: .leading) {
                        Text("سطوع الشاشة: \(Fmt.percent(brightness * 100))").font(.subheadline)
                        Slider(value: $brightness, in: 0...1) { _ in
                            UIScreen.main.brightness = CGFloat(brightness)
                        }
                    }
                }
                .padding()
                .background(.thinMaterial, in: RoundedRectangle(cornerRadius: 20))

                VStack(alignment: .leading, spacing: 12) {
                    Label("معلومات الجهاز الكاملة", systemImage: "iphone").font(.headline)
                    infoRow("الطراز", DeviceInfo.specs.name)
                    infoRow("معرّف الطراز", DeviceInfo.modelIdentifier)
                    infoRow("المعالج", DeviceInfo.specs.chip)
                    infoRow("الأنوية", "\(ProcessInfo.processInfo.processorCount)")
                    infoRow("الذاكرة العشوائية", Fmt.bytes(ProcessInfo.processInfo.physicalMemory))
                    infoRow("النظام", "\(UIDevice.current.systemName) \(UIDevice.current.systemVersion)")
                    infoRow("Face ID", faceIDAvailable ? "متاح" : "غير متاح")
                    infoRow("دقة الشاشة",
                            "\(Int(UIScreen.main.nativeBounds.width))×\(Int(UIScreen.main.nativeBounds.height))")
                    infoRow("إصدار التطبيق", "2.1")
                }
                .padding()
                .background(.thinMaterial, in: RoundedRectangle(cornerRadius: 20))

                SecurityCard()
            }
            .padding()
        }
        .navigationTitle("فحوصات")
        .fullScreenCover(item: Binding(
            get: { screenTestColor.map { IdentifiedColor(color: $0) } },
            set: { screenTestColor = $0?.color }
        )) { identified in
            identified.color
                .ignoresSafeArea()
                .onTapGesture { screenTestColor = nil }
        }
    }

    private func toggleTorch() {
        guard let device = AVCaptureDevice.default(for: .video), device.hasTorch else { return }
        do {
            try device.lockForConfiguration()
            device.torchMode = torchOn ? .off : .on
            device.unlockForConfiguration()
            torchOn.toggle()
        } catch {
            print(error)
        }
    }

    private func infoRow(_ label: String, _ value: String) -> some View {
        HStack {
            Text(label).foregroundStyle(.secondary)
            Spacer()
            Text(value).fontWeight(.semibold)
        }
        .font(.subheadline)
    }
}

struct IdentifiedColor: Identifiable {
    let color: Color
    var id: String { color.description }
}
