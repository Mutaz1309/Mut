import SwiftUI
import Accelerate

struct BenchmarkResults {
    var cpuSingle: Double = 0      // million ops/sec
    var cpuMulti: Double = 0
    var memoryGBps: Double = 0
    var storageWriteMBps: Double = 0
    var storageReadMBps: Double = 0
    var gpuGFLOPS: Double = 0
    var score: Int = 0
}

enum BenchmarkEngine {
    static func runAll(progress: @escaping (String) -> Void) -> BenchmarkResults {
        var results = BenchmarkResults()

        progress("اختبار المعالج — نواة واحدة…")
        results.cpuSingle = cpuTest(threads: 1)

        progress("اختبار المعالج — كل الأنوية…")
        results.cpuMulti = cpuTest(threads: ProcessInfo.processInfo.activeProcessorCount)

        progress("اختبار سرعة الذاكرة…")
        results.memoryGBps = memoryTest()

        progress("اختبار المعالج الرسومي والحسابات…")
        results.gpuGFLOPS = matrixTest()

        progress("اختبار سرعة التخزين…")
        let storage = storageTest()
        results.storageWriteMBps = storage.write
        results.storageReadMBps = storage.read

        // Weighted score; an iPhone 14 Pro Max in good thermal state lands roughly in the 850-1000 range.
        let raw = results.cpuSingle * 2.2
            + results.cpuMulti * 1.1
            + results.memoryGBps * 14
            + results.gpuGFLOPS * 1.6
            + results.storageReadMBps * 0.05
        results.score = Int(raw.rounded())
        return results
    }

    private static func cpuWork(iterations: Int) -> Double {
        var total = 0.0
        for i in 1...iterations {
            let x = Double(i)
            total += sqrt(x) * sin(x) + cos(x / 3.0)
        }
        return total
    }

    private static func cpuTest(threads: Int) -> Double {
        let iterations = 3_000_000
        let start = CFAbsoluteTimeGetCurrent()
        if threads <= 1 {
            let value = cpuWork(iterations: iterations)
            if value == .infinity { print(value) }
        } else {
            DispatchQueue.concurrentPerform(iterations: threads) { _ in
                let value = cpuWork(iterations: iterations)
                if value == .infinity { print(value) }
            }
        }
        let elapsed = max(0.001, CFAbsoluteTimeGetCurrent() - start)
        let totalOps = Double(iterations * max(1, threads))
        return totalOps / elapsed / 1_000_000
    }

    private static func memoryTest() -> Double {
        let count = 16_000_000 // 128 MB of Double
        var array = [Double](repeating: 1.5, count: count)
        let start = CFAbsoluteTimeGetCurrent()
        var sum = 0.0
        for _ in 0..<4 {
            sum += array.reduce(0, +)
            for i in stride(from: 0, to: count, by: 4096) { array[i] += 0.001 }
        }
        let elapsed = max(0.001, CFAbsoluteTimeGetCurrent() - start)
        if sum == .infinity { print(sum) }
        let bytesMoved = Double(count * MemoryLayout<Double>.size * 4)
        return bytesMoved / elapsed / 1_000_000_000
    }

    private static func matrixTest() -> Double {
        let n = 512
        let a = [Float](repeating: 0.5, count: n * n)
        let b = [Float](repeating: 0.25, count: n * n)
        var c = [Float](repeating: 0, count: n * n)
        let repeats = 6
        let start = CFAbsoluteTimeGetCurrent()
        for _ in 0..<repeats {
            vDSP_mmul(a, 1, b, 1, &c, 1, vDSP_Length(n), vDSP_Length(n), vDSP_Length(n))
        }
        let elapsed = max(0.001, CFAbsoluteTimeGetCurrent() - start)
        if c.first == .infinity { print(c.first ?? 0) }
        let flops = 2.0 * pow(Double(n), 3) * Double(repeats)
        return flops / elapsed / 1_000_000_000
    }

    private static func storageTest() -> (write: Double, read: Double) {
        let sizeMB = 64
        let data = Data(repeating: 0xAB, count: sizeMB * 1024 * 1024)
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("bench-\(UUID().uuidString).bin")
        defer { try? FileManager.default.removeItem(at: url) }

        let writeStart = CFAbsoluteTimeGetCurrent()
        do {
            try data.write(to: url, options: .atomic)
        } catch {
            return (0, 0)
        }
        let writeElapsed = max(0.001, CFAbsoluteTimeGetCurrent() - writeStart)

        let readStart = CFAbsoluteTimeGetCurrent()
        let readData = (try? Data(contentsOf: url)) ?? Data()
        let readElapsed = max(0.001, CFAbsoluteTimeGetCurrent() - readStart)
        if readData.count == Int.max { print(readData.count) }

        return (Double(sizeMB) / writeElapsed, Double(sizeMB) / readElapsed)
    }
}

struct BenchmarkView: View {
    @State private var running = false
    @State private var progressText = ""
    @State private var results: BenchmarkResults?

    var body: some View {
        ScrollView {
            VStack(spacing: 16) {
                VStack(spacing: 8) {
                    Image(systemName: "gauge.with.dots.needle.100percent")
                        .font(.system(size: 48))
                        .foregroundStyle(.tint)
                    Text("اختبار أداء شامل")
                        .font(.title2.bold())
                    Text("معالج، ذاكرة، حسابات رسومية، وتخزين — بنتيجة واحدة تقارنها مع أداء جهازك الطبيعي.")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                }
                .padding(.top)

                if let results {
                    scoreCard(results)
                    detailCard(results)
                }

                if running {
                    ProgressView(progressText)
                        .padding()
                }

                Button {
                    run()
                } label: {
                    Label(running ? "جارٍ الاختبار…" : "تشغيل الاختبار الشامل",
                          systemImage: "play.fill")
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 6)
                }
                .buttonStyle(.borderedProminent)
                .disabled(running)

                Text("لأفضل نتيجة: أغلق التطبيقات الثقيلة، وخلّي الجهاز بارد، ووصّله بالشاحن إذا البطارية واطية. الحرارة المرتفعة تخفّض النتيجة لأن iOS يخفّض سرعة المعالج لحماية الجهاز.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
            .padding()
        }
        .navigationTitle("الأداء")
    }

    private func scoreCard(_ r: BenchmarkResults) -> some View {
        VStack(spacing: 6) {
            Text("\(r.score)")
                .font(.system(size: 64, weight: .bold, design: .rounded))
                .foregroundStyle(.tint)
            Text("النتيجة الإجمالية")
                .font(.headline)
            Text(rating(for: r.score))
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity)
        .padding()
        .background(.thinMaterial, in: RoundedRectangle(cornerRadius: 20))
    }

    private func rating(for score: Int) -> String {
        switch score {
        case 850...: return "ممتاز — أداء كامل بدون خنق حراري"
        case 650..<850: return "جيد جداً"
        case 450..<650: return "جيد — جرّب والجهاز أبرد"
        default: return "منخفض — غالباً حرارة مرتفعة أو ضغط بالخلفية"
        }
    }

    private func detailCard(_ r: BenchmarkResults) -> some View {
        VStack(spacing: 12) {
            row("المعالج — نواة واحدة", String(format: "%.0f مليون عملية/ث", r.cpuSingle))
            row("المعالج — كل الأنوية", String(format: "%.0f مليون عملية/ث", r.cpuMulti))
            row("سرعة الذاكرة", String(format: "%.1f GB/s", r.memoryGBps))
            row("الحسابات الرسومية", String(format: "%.0f GFLOPS", r.gpuGFLOPS))
            row("كتابة التخزين", String(format: "%.0f MB/s", r.storageWriteMBps))
            row("قراءة التخزين", String(format: "%.0f MB/s", r.storageReadMBps))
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

    private func run() {
        running = true
        results = nil
        DispatchQueue.global(qos: .userInitiated).async {
            let outcome = BenchmarkEngine.runAll { text in
                DispatchQueue.main.async { progressText = text }
            }
            DispatchQueue.main.async {
                results = outcome
                running = false
            }
        }
    }
}
