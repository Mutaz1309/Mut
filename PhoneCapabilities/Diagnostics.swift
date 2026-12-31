import SwiftUI
import UIKit
import AVFoundation
import BackgroundTasks
import UserNotifications

// MARK: - Event log (local only, never leaves the device)

struct DiagEvent: Codable, Identifiable {
    var id: Date { date }
    let date: Date
    let title: String
    let detail: String
}

final class DiagnosticsLog: ObservableObject {
    static let shared = DiagnosticsLog()
    @Published var events: [DiagEvent] = []

    private init() {
        if let data = UserDefaults.standard.data(forKey: "diagEvents"),
           let decoded = try? JSONDecoder().decode([DiagEvent].self, from: data) {
            events = decoded
        }
    }

    func add(_ title: String, _ detail: String) {
        let event = DiagEvent(date: Date(), title: title, detail: detail)
        DispatchQueue.main.async {
            self.events.insert(event, at: 0)
            self.events = Array(self.events.prefix(100))
            if let data = try? JSONEncoder().encode(self.events) {
                UserDefaults.standard.set(data, forKey: "diagEvents")
            }
        }
    }

    func clear() {
        events = []
        UserDefaults.standard.removeObject(forKey: "diagEvents")
    }
}

// MARK: - CarPlay detection

enum CarPlayDetector {
    static var isConnected: Bool {
        let route = AVAudioSession.sharedInstance().currentRoute
        if route.outputs.contains(where: { $0.portType == .carAudio }) { return true }
        return UIScreen.screens.count > 1
    }
}

// MARK: - Background refresh (system-scheduled, battery friendly)

enum BackgroundRefresh {
    static let identifier = "com.mutaz.phonecapabilities.refresh"

    static func register() {
        BGTaskScheduler.shared.register(forTaskWithIdentifier: identifier, using: nil) { task in
            guard let refreshTask = task as? BGAppRefreshTask else {
                task.setTaskCompleted(success: false)
                return
            }
            handle(refreshTask)
        }
    }

    static func schedule() {
        let request = BGAppRefreshTaskRequest(identifier: identifier)
        request.earliestBeginDate = Date(timeIntervalSinceNow: 15 * 60)
        try? BGTaskScheduler.shared.submit(request)
    }

    private static func handle(_ task: BGAppRefreshTask) {
        schedule()
        UIDevice.current.isBatteryMonitoringEnabled = true
        let thermal = ProcessInfo.processInfo.thermalState
        let charging = UIDevice.current.batteryState == .charging
            || UIDevice.current.batteryState == .full

        if thermal.isWarning || (charging && thermal == .fair) {
            let content = UNMutableNotificationContent()
            content.title = charging ? "الجهاز يسخن أثناء الشحن" : "تحذير حرارة الجهاز"
            content.body = "حرارة الهاتف \(thermal.arabicName). الأداء قد ينخفض مؤقتاً. شيل الكفر وخلّيه يبرد، وخفف الشحن اللاسلكي إذا بتقدر."
            content.sound = .default
            let request = UNNotificationRequest(
                identifier: "bg-thermal-\(Date().timeIntervalSince1970)",
                content: content, trigger: nil)
            UNUserNotificationCenter.current().add(request)
            DiagnosticsLog.shared.add("فحص خلفي: حرارة مرتفعة",
                                      "الحرارة \(thermal.arabicName) — الشحن: \(charging ? "موصول" : "غير موصول")")
        }
        task.setTaskCompleted(success: true)
    }
}

// MARK: - Cards

struct CarPlayCard: View {
    @EnvironmentObject var monitor: SystemMonitor
    @State private var connected = CarPlayDetector.isConnected

    private var likelyCauses: [String] {
        var causes: [String] = []
        if monitor.thermal != .nominal {
            causes.append("حرارة الجهاز \(monitor.thermal.arabicName): iOS بيخفّض سرعة المعالج، وهاد أشهر سبب تعليق مع CarPlay اللاسلكي والشحن مع بعض.")
        }
        if monitor.batteryState == .charging {
            causes.append("الشحن أثناء CarPlay اللاسلكي بيرفع الحرارة بسرعة، خصوصاً مع كفر أو شحن لاسلكي.")
        }
        if monitor.cpuPercent > 60 {
            causes.append("ضغط معالج عالي هلا (\(Fmt.percent(monitor.cpuPercent))): فيديو أو تطبيق ثقيل شغّال بالخلفية.")
        }
        if monitor.ramPercent > 80 {
            causes.append("الذاكرة مضغوطة (\(Fmt.percent(monitor.ramPercent))): جرّب زر تنظيف الذاكرة بتبويب التنظيف.")
        }
        if causes.isEmpty {
            causes.append("ما في ضغط واضح هلا. التعليق غالباً بيجي من اجتماع: CarPlay لاسلكي + شحن + فيديو/سناب + حرارة.")
        }
        return causes
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Label("تشخيص CarPlay والتعليق", systemImage: "car.fill").font(.headline)
            HStack {
                Text("CarPlay").foregroundStyle(.secondary)
                Spacer()
                Text(connected ? "متصل هلا" : "مش متصل هلا")
                    .fontWeight(.semibold)
                    .foregroundStyle(connected ? .green : .secondary)
            }
            .font(.subheadline)

            ForEach(likelyCauses, id: \.self) { cause in
                HStack(alignment: .top, spacing: 8) {
                    Image(systemName: "exclamationmark.circle")
                        .foregroundStyle(.orange)
                    Text(cause).font(.footnote)
                }
            }

            Text("عشان يخف التعليق بسيارتك: وصّل بكبل بدل اللاسلكي إذا بتقدر، شيل الكفر وقت الشحن، نزّل الأغاني أوفلاين بدل البث، وسكّر سناب ويوتيوب من الخلفية وقت السواقة. وافتح هالتطبيق وانت موصول عشان تشوف الحرارة والضغط لحظتها.")
                .font(.footnote)
                .foregroundStyle(.secondary)

            Button {
                connected = CarPlayDetector.isConnected
                monitor.refresh()
                DiagnosticsLog.shared.add(
                    "فحص CarPlay يدوي",
                    "متصل: \(connected ? "نعم" : "لا") — حرارة: \(monitor.thermal.arabicName) — معالج: \(Fmt.percent(monitor.cpuPercent)) — ذاكرة: \(Fmt.percent(monitor.ramPercent)) — شحن: \(monitor.batteryState == .charging ? "نعم" : "لا")")
            } label: {
                Label("فحص وتسجيل الحالة هلا", systemImage: "stethoscope")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.bordered)
        }
        .padding()
        .background(.thinMaterial, in: RoundedRectangle(cornerRadius: 20))
        .onAppear { connected = CarPlayDetector.isConnected }
    }
}

struct EventLogCard: View {
    @ObservedObject private var log = DiagnosticsLog.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Label("سجل الأحداث", systemImage: "list.bullet.rectangle").font(.headline)
                Spacer()
                if !log.events.isEmpty {
                    Button("مسح") { log.clear() }.font(.footnote)
                }
            }
            if log.events.isEmpty {
                Text("لسه ما في أحداث مسجلة. بينسجل هون: سخونة الجهاز، فحوصات CarPlay، وضغط الذاكرة.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            } else {
                ForEach(log.events.prefix(15)) { event in
                    VStack(alignment: .leading, spacing: 2) {
                        HStack {
                            Text(event.title).font(.subheadline.bold())
                            Spacer()
                            Text(event.date, style: .time)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        Text(event.detail)
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                    Divider()
                }
            }
        }
        .padding()
        .background(.thinMaterial, in: RoundedRectangle(cornerRadius: 20))
    }
}

struct SecurityCard: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Label("الأمان والخصوصية", systemImage: "lock.shield").font(.headline)
            securityRow("ما في أي اتصال بالإنترنت من التطبيق، ولا سيرفرات، ولا تتبع.")
            securityRow("ما في مكتبات خارجية — بس أدوات Apple الرسمية، والكود مفتوح بمستودعك على GitHub بتقدر تفحصه.")
            securityRow("بياناتك (سجل البطارية والأحداث) بتنحفظ على جهازك بس وما بتطلع منه.")
            securityRow("الأذونات بس: الصور (لتحليلها وحذف ما تختاره) والإشعارات (لتحذيرات الحرارة).")
            securityRow("التطبيق ما بيفتح Safari ولا روابط خارجية، فما في طريق لصفحة ويب تخترقه أو تضرب جهازك عن طريقه.")
        }
        .padding()
        .background(.thinMaterial, in: RoundedRectangle(cornerRadius: 20))
    }

    private func securityRow(_ text: String) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: "checkmark.shield")
                .foregroundStyle(.green)
            Text(text).font(.footnote)
        }
    }
}
