import SwiftUI
import Photos
import UIKit

struct LargeAsset: Identifiable {
    let asset: PHAsset
    let size: Int64
    var id: String { asset.localIdentifier }
    var title: String {
        let date = asset.creationDate.map {
            DateFormatter.localizedString(from: $0, dateStyle: .medium, timeStyle: .none)
        } ?? "بدون تاريخ"
        if asset.mediaType == .video {
            let minutes = Int(asset.duration) / 60
            let seconds = Int(asset.duration) % 60
            return "فيديو \(minutes):\(String(format: "%02d", seconds)) — \(date)"
        }
        return "صورة — \(date)"
    }
}

final class PhotoAnalyzer: ObservableObject {
    @Published var authorized = false
    @Published var analyzing = false
    @Published var photoCount = 0
    @Published var videoCount = 0
    @Published var screenshotCount = 0
    @Published var totalSize: Int64 = 0
    @Published var largeAssets: [LargeAsset] = []
    @Published var duplicateExtras: [PHAsset] = []
    @Published var duplicateSize: Int64 = 0
    @Published var message: String?

    func requestAndAnalyze() {
        PHPhotoLibrary.requestAuthorization(for: .readWrite) { [weak self] status in
            DispatchQueue.main.async {
                guard let self else { return }
                self.authorized = (status == .authorized || status == .limited)
                if self.authorized {
                    self.analyze()
                } else {
                    self.message = "ما في إذن وصول للصور. فعّله من الإعدادات ← الخصوصية ← الصور."
                }
            }
        }
    }

    private func assetSize(_ asset: PHAsset) -> Int64 {
        guard let resource = PHAssetResource.assetResources(for: asset).first else { return 0 }
        if let size = resource.value(forKey: "fileSize") as? Int64 { return size }
        if let size = resource.value(forKey: "fileSize") as? NSNumber { return size.int64Value }
        return 0
    }

    private func analyze() {
        analyzing = true
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            guard let self else { return }
            let all = PHAsset.fetchAssets(with: nil)
            var photos = 0, videos = 0, screenshots = 0
            var total: Int64 = 0
            var large: [LargeAsset] = []
            var groups: [String: [(PHAsset, Int64)]] = [:]

            all.enumerateObjects { asset, _, _ in
                let size = self.assetSize(asset)
                total += size
                switch asset.mediaType {
                case .image:
                    photos += 1
                    if asset.mediaSubtypes.contains(.photoScreenshot) { screenshots += 1 }
                case .video:
                    videos += 1
                default:
                    break
                }
                if size > 50 * 1024 * 1024 {
                    large.append(LargeAsset(asset: asset, size: size))
                }
                if asset.mediaType == .image, size > 0, let date = asset.creationDate {
                    let key = "\(asset.pixelWidth)x\(asset.pixelHeight)-\(size)-\(Int(date.timeIntervalSince1970))"
                    groups[key, default: []].append((asset, size))
                }
            }

            var extras: [PHAsset] = []
            var extrasSize: Int64 = 0
            for group in groups.values where group.count > 1 {
                for item in group.dropFirst() {
                    extras.append(item.0)
                    extrasSize += item.1
                }
            }

            DispatchQueue.main.async {
                self.photoCount = photos
                self.videoCount = videos
                self.screenshotCount = screenshots
                self.totalSize = total
                self.largeAssets = large.sorted { $0.size > $1.size }.prefix(50).map { $0 }
                self.duplicateExtras = extras
                self.duplicateSize = extrasSize
                self.analyzing = false
            }
        }
    }

    func delete(_ assets: [PHAsset], label: String) {
        guard !assets.isEmpty else { return }
        PHPhotoLibrary.shared().performChanges {
            PHAssetChangeRequest.deleteAssets(assets as NSFastEnumeration)
        } completionHandler: { [weak self] success, error in
            DispatchQueue.main.async {
                guard let self else { return }
                if success {
                    self.message = "تم حذف \(label). تذكّر: المحذوفات تبقى ٣٠ يوماً في «المحذوفة مؤخراً» قبل ما تفرغ المساحة فعلياً."
                    self.analyze()
                } else {
                    self.message = "ما تم الحذف: \(error?.localizedDescription ?? "سبب غير معروف")"
                }
            }
        }
    }
}

struct CleanupView: View {
    @EnvironmentObject var monitor: SystemMonitor
    @StateObject private var analyzer = PhotoAnalyzer()
    @State private var purging = false
    @State private var purgeResult: String?
    @State private var confirmDeleteLarge = false
    @State private var confirmDeleteDuplicates = false

    var body: some View {
        ScrollView {
            VStack(spacing: 16) {
                ramCard
                storageCard
                photosCard
                if let message = analyzer.message {
                    Text(message)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            .padding()
        }
        .navigationTitle("التنظيف")
        .confirmationDialog("حذف أكبر الملفات المعروضة؟",
                            isPresented: $confirmDeleteLarge, titleVisibility: .visible) {
            Button("حذف", role: .destructive) {
                analyzer.delete(analyzer.largeAssets.map(\.asset), label: "أكبر الملفات")
            }
            Button("إلغاء", role: .cancel) {}
        }
        .confirmationDialog("حذف الصور المكررة والإبقاء على نسخة واحدة؟",
                            isPresented: $confirmDeleteDuplicates, titleVisibility: .visible) {
            Button("حذف المكرر", role: .destructive) {
                analyzer.delete(analyzer.duplicateExtras, label: "الصور المكررة")
            }
            Button("إلغاء", role: .cancel) {}
        }
    }

    private var ramCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            Label("ذاكرة RAM", systemImage: "memorychip").font(.headline)
            row("المستخدمة", "\(Fmt.bytes(monitor.ramUsed)) من \(Fmt.bytes(monitor.ramTotal))")
            row("المتاحة تقريباً", Fmt.bytes(monitor.ramFree))
            row("المضغوطة", Fmt.bytes(monitor.ramCompressed))
            ProgressView(value: monitor.ramPercent / 100)

            Button {
                purgeMemory()
            } label: {
                Label(purging ? "جارٍ التنظيف…" : "تنظيف الذاكرة الآن",
                      systemImage: "wand.and.stars")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .disabled(purging)

            if let purgeResult {
                Text(purgeResult).font(.footnote).foregroundStyle(.secondary)
            }
            Text("iOS يدير الذاكرة بنفسه وما بيسمح لأي تطبيق يفرّغ ذاكرة تطبيقات ثانية مباشرة. هالزر بيضغط الذاكرة مؤقتاً بطريقة بتخلي النظام يحرّر الكاش والتطبيقات الخاملة، وبعدين بيحرّر كل شي.")
                .font(.footnote)
                .foregroundStyle(.secondary)
        }
        .padding()
        .background(.thinMaterial, in: RoundedRectangle(cornerRadius: 20))
    }

    private var storageCard: some View {
        let storage = DeviceInfo.storage
        let used = max(0, storage.total - storage.available)
        return VStack(alignment: .leading, spacing: 12) {
            Label("التخزين والتطبيقات غير المستخدمة", systemImage: "internaldrive").font(.headline)
            row("المساحة الكلية", Fmt.bytes(storage.total))
            row("المستخدمة", Fmt.bytes(used))
            row("المتاحة", Fmt.bytes(storage.available))
            ProgressView(value: storage.total > 0 ? Double(used) / Double(storage.total) : 0)

            Text("iOS ما بيسمح لأي تطبيق يشوف قائمة تطبيقاتك أو يحذفها من داخله — هاي صلاحية نظام فقط. بس صفحة تخزين iPhone بتعرض كل تطبيق مع «آخر استخدام» وحجمه، ومنها بتقدر تحذفه أو تفرّغه (Offload) وتبقي بياناته.")
                .font(.footnote)
                .foregroundStyle(.secondary)

            Button {
                openSystemSettings(path: "App-Prefs:root=General&path=STORAGE_MGMT")
            } label: {
                Label("فتح تخزين iPhone — التطبيقات وآخر استخدام", systemImage: "arrow.up.forward.app")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.bordered)

            Button {
                openSystemSettings(path: "App-Prefs:root=BATTERY_USAGE")
            } label: {
                Label("فتح بطارية iOS — أكثر التطبيقات استهلاكاً", systemImage: "battery.25percent")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.bordered)
        }
        .padding()
        .background(.thinMaterial, in: RoundedRectangle(cornerRadius: 20))
    }

    private var photosCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            Label("الصور والفيديوهات", systemImage: "photo.stack").font(.headline)

            if !analyzer.authorized {
                Text("حلّل مكتبة صورك: أكبر الفيديوهات، الصور المكررة، ولقطات الشاشة — واحذف اللي ما بدك ياه من هون مباشرة.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                Button {
                    analyzer.requestAndAnalyze()
                } label: {
                    Label("تحليل الصور والفيديوهات", systemImage: "magnifyingglass")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
            } else if analyzer.analyzing {
                ProgressView("جارٍ تحليل المكتبة…")
            } else {
                row("الصور", "\(analyzer.photoCount)")
                row("الفيديوهات", "\(analyzer.videoCount)")
                row("لقطات الشاشة", "\(analyzer.screenshotCount)")
                row("حجم المكتبة التقريبي", Fmt.bytes(analyzer.totalSize))
                row("صور مكررة قابلة للحذف",
                    "\(analyzer.duplicateExtras.count) — \(Fmt.bytes(analyzer.duplicateSize))")

                if !analyzer.duplicateExtras.isEmpty {
                    Button(role: .destructive) {
                        confirmDeleteDuplicates = true
                    } label: {
                        Label("حذف الصور المكررة", systemImage: "trash")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.bordered)
                }

                if !analyzer.largeAssets.isEmpty {
                    Divider()
                    Text("أكبر الملفات (فوق ٥٠ MB)").font(.subheadline.bold())
                    ForEach(analyzer.largeAssets.prefix(15)) { item in
                        HStack {
                            Text(item.title).font(.footnote).lineLimit(1)
                            Spacer()
                            Text(Fmt.bytes(item.size)).font(.footnote.bold())
                            Button(role: .destructive) {
                                analyzer.delete([item.asset], label: "الملف")
                            } label: {
                                Image(systemName: "trash")
                            }
                        }
                    }
                    Button(role: .destructive) {
                        confirmDeleteLarge = true
                    } label: {
                        Label("حذف كل الملفات الكبيرة المعروضة", systemImage: "trash.fill")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.bordered)
                } else {
                    Text("ما في ملفات أكبر من ٥٠ MB. مكتبتك نظيفة.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }

                Button {
                    analyzer.requestAndAnalyze()
                } label: {
                    Label("إعادة التحليل", systemImage: "arrow.clockwise")
                }
                .font(.footnote)
            }
        }
        .padding()
        .background(.thinMaterial, in: RoundedRectangle(cornerRadius: 20))
    }

    private func row(_ label: String, _ value: String) -> some View {
        HStack {
            Text(label).foregroundStyle(.secondary)
            Spacer()
            Text(value).fontWeight(.semibold)
        }
        .font(.subheadline)
    }

    private func openSystemSettings(path: String) {
        if let url = URL(string: path), UIApplication.shared.canOpenURL(url) {
            UIApplication.shared.open(url)
        } else if let url = URL(string: UIApplication.openSettingsURLString) {
            UIApplication.shared.open(url)
        }
    }

    private func purgeMemory() {
        purging = true
        purgeResult = nil
        let availableBefore = monitor.availableForApp
        DispatchQueue.global(qos: .userInitiated).async {
            var blocks: [UnsafeMutableRawPointer] = []
            let chunk = 64 * 1024 * 1024
            // Allocate gradually and touch pages to create real memory pressure,
            // stopping well before this app itself risks being terminated.
            for _ in 0..<16 {
                if os_proc_available_memory() < 350 * 1024 * 1024 { break }
                guard let block = malloc(chunk) else { break }
                memset(block, 0x5A, chunk)
                blocks.append(block)
            }
            Thread.sleep(forTimeInterval: 0.6)
            for block in blocks { free(block) }
            URLCache.shared.removeAllCachedResponses()
            DispatchQueue.main.async {
                monitor.refresh()
                let after = monitor.availableForApp
                let freedMB = (Int64(after) - Int64(availableBefore)) / (1024 * 1024)
                purgeResult = freedMB > 20
                    ? "تم. تحرّر تقريباً \(freedMB) MB إضافية لهالتطبيق بعد التنظيف، والنظام حرّر كاش التطبيقات الخاملة."
                    : "تم التنظيف. الذاكرة كانت أصلاً بحالة منيحة، فما في فرق كبير — وهاد طبيعي لأن iOS بيحرّر الذاكرة لحاله عند الحاجة."
                purging = false
            }
        }
    }
}
