import IOKit
import SwiftUI

/// Slower readings for the Mac page. Processor and memory come from StatsService.
struct MacFacts {
    var memoryPressure = 1                       // 1 normal, 2 high, 4 critical
    var diskFree = 0.0, diskTotal = 1.0          // bytes
    var cycles: Int?, health: Int?, batteryTemp: Double?
    var boot = Date()
    static let chip = text("machdep.cpu.brand_string")
    static let cores = ProcessInfo.processInfo.processorCount
    static let memoryTotal = Double(ProcessInfo.processInfo.physicalMemory)

    static func read() -> MacFacts {
        var f = MacFacts()
        var level: Int32 = 1, n = MemoryLayout<Int32>.size
        if sysctlbyname("kern.memorystatus_vm_pressure_level", &level, &n, nil, 0) == 0 { f.memoryPressure = Int(level) }
        var tv = timeval(); n = MemoryLayout<timeval>.size
        if sysctlbyname("kern.boottime", &tv, &n, nil, 0) == 0 { f.boot = Date(timeIntervalSince1970: Double(tv.tv_sec)) }
        if let v = try? URL(fileURLWithPath: NSHomeDirectory()).resourceValues(forKeys: [.volumeTotalCapacityKey, .volumeAvailableCapacityForImportantUsageKey]) {
            f.diskTotal = max(Double(v.volumeTotalCapacity ?? 1), 1)
            f.diskFree = Double(v.volumeAvailableCapacityForImportantUsage ?? 0)
        }
        let s = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("AppleSmartBattery"))
        if s != 0 {
            func num(_ k: String) -> Int? { IORegistryEntryCreateCFProperty(s, k as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue() as? Int }
            f.cycles = num("CycleCount")
            if let full = num("NominalChargeCapacity"), let new = num("DesignCapacity"), new > 0 { f.health = min(full * 100 / new, 100) }
            f.batteryTemp = num("Temperature").map { Double($0) / 100 }
            IOObjectRelease(s)
        }
        return f
    }
    private static func text(_ k: String) -> String {
        var n = 0
        sysctlbyname(k, nil, &n, nil, 0)
        var b = [CChar](repeating: 0, count: max(n, 1))
        sysctlbyname(k, &b, &n, nil, 0)
        return String(cString: b)
    }
}

/// Bytes moved through the real network interfaces (Wi‑Fi and cable) since the last call.
struct NetMeter {
    private var last: [String: (UInt32, UInt32)] = [:]
    private var date = Date.distantPast
    mutating func rates() -> (down: Double, up: Double)? {
        var list: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&list) == 0 else { return nil }
        defer { freeifaddrs(list) }
        var now: [String: (UInt32, UInt32)] = [:], down = 0.0, up = 0.0
        var p = list
        while let i = p?.pointee {
            p = i.ifa_next
            let name = String(cString: i.ifa_name)
            guard name.hasPrefix("en"), i.ifa_addr?.pointee.sa_family == UInt8(AF_LINK),
                  let d = i.ifa_data?.assumingMemoryBound(to: if_data.self).pointee else { continue }
            now[name] = (d.ifi_ibytes, d.ifi_obytes)
            // 32-bit counters wrap around, and so does this subtraction.
            if let l = last[name] { down += Double(d.ifi_ibytes &- l.0); up += Double(d.ifi_obytes &- l.1) }
        }
        let gap = Date().timeIntervalSince(date)
        last = now; date = Date()
        return gap > 0.2 && gap < 10 ? (down / gap, up / gap) : nil
    }
}

struct MacCard: View {
    @ObservedObject var stats = StatsService.shared
    @ObservedObject var model = NotchModel.shared
    var body: some View {
        let f = stats.facts
        VStack(spacing: 7) {
            HStack(spacing: 7) {
                tile(L("المعالج", "Processor"), "cpu", percent(stats.cpu), L("\u{2068}\(MacFacts.chip)\u{2069} · \(MacFacts.cores) أنوية", "\(MacFacts.chip) · \(MacFacts.cores) cores"), hot: stats.cpu > 0.85) { Spark(values: stats.history) }
                tile(L("الذاكرة", "Memory"), "memorychip", percent(stats.memory),
                     L("\(size(stats.memory * MacFacts.memoryTotal, 1024)) من \(size(MacFacts.memoryTotal, 1024))", "\(size(stats.memory * MacFacts.memoryTotal, 1024)) of \(size(MacFacts.memoryTotal, 1024))"), hot: f.memoryPressure > 1) { Bar(value: stats.memory, hot: f.memoryPressure > 1) }
                tile(L("التخزين", "Storage"), "internaldrive", percent(1 - f.diskFree / f.diskTotal),
                     L("فاضي \(size(f.diskFree, 1000))", "\(size(f.diskFree, 1000)) free"), hot: f.diskFree / f.diskTotal < 0.1) { Bar(value: 1 - f.diskFree / f.diskTotal, hot: f.diskFree / f.diskTotal < 0.1) }
            }
            HStack(spacing: 7) {
                tile(L("البطارية", "Battery"), model.charging ? "battery.100percent.bolt" : "battery.75percent", "\(model.battery)%",
                     [f.health.map { L("الصحة \($0)%", "Health \($0)%") }, f.cycles.map { L("الدورات \($0)", "\($0) cycles") }].compactMap { $0 }.joined(separator: " · "), hot: !model.charging && model.battery <= 20) {
                    Bar(value: Double(model.battery) / 100, hot: !model.charging && model.battery <= 20)
                }
                tile(L("الإنترنت", "Network"), "network", nil, nil) {
                    HStack(spacing: 10) { rate("arrow.down", stats.net.down); rate("arrow.up", stats.net.up) }
                }
                tile(L("الحرارة", "Thermals"), "thermometer.medium", heat.0, L("شغّال من \(uptime(f.boot))", "Up \(uptime(f.boot))"), hot: heat.1) { EmptyView() }
            }
        }
    }

    private func tile(_ name: String, _ icon: String, _ value: String?, _ note: String?, hot: Bool = false, @ViewBuilder _ extra: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 5) {
                Image(systemName: icon).font(.system(size: 10, weight: .semibold)).foregroundStyle(Look.accent)
                Text(name).font(.system(size: 11, weight: .medium)).foregroundStyle(.white.opacity(0.65))
                Spacer(minLength: 0)
                if let value {
                    Text(value).font(.system(size: 14, weight: .bold, design: .rounded)).monospacedDigit().foregroundStyle(hot ? Look.coral : .white)
                }
            }
            extra()
            if let note { Text(note).font(.system(size: 9.5)).foregroundStyle(.white.opacity(0.5)).lineLimit(1).minimumScaleFactor(0.8) }
        }
        .environment(\.layoutDirection, Lang.direction)
        .padding(.horizontal, 11).frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Look.card, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .accessibilityElement(children: .combine)
    }
    private func rate(_ icon: String, _ v: Double) -> some View {
        HStack(spacing: 3) {
            Image(systemName: icon).font(.system(size: 8, weight: .bold)).foregroundStyle(Look.accent)
            Text(speed(v)).font(.system(size: 11, weight: .semibold, design: .rounded)).monospacedDigit()
        }.environment(\.layoutDirection, .leftToRight).fixedSize().frame(maxWidth: .infinity, alignment: .leading)
    }

    private var heat: (String, Bool) {
        switch ProcessInfo.processInfo.thermalState {
        case .nominal: return (L("طبيعية", "Normal"), false)
        case .fair: return (L("دافي", "Warm"), false)
        case .serious: return (L("حامي", "Hot"), true)
        default: return (L("حامي كثير", "Very hot"), true)
        }
    }
    private func percent(_ v: Double) -> String { "\(Int((min(max(v, 0), 1) * 100).rounded()))%" }
    /// Left-to-right marks keep "8.1 GB" in order inside Arabic text.
    private func size(_ b: Double, _ k: Double) -> String {
        let g = b / (k * k * k)
        return "\u{2066}" + String(format: g >= 100 || g == g.rounded() ? "%.0f GB" : "%.1f GB", g) + "\u{2069}"
    }
    private func speed(_ b: Double) -> String { b >= 1e6 ? String(format: "%.1f MB/s", b / 1e6) : String(format: "%.0f KB/s", b / 1e3) }
    private func uptime(_ d: Date) -> String {
        let h = Int(Date().timeIntervalSince(d) / 3600)
        return h >= 24 ? L("\(h / 24) يوم و\(h % 24) ساعة", "\(h / 24)d \(h % 24)h") : h > 0 ? L("\(h) ساعة", "\(h)h") : L("أقل من ساعة", "under 1h")
    }
}

private struct Bar: View {
    let value: Double, hot: Bool
    var body: some View {
        GeometryReader { g in
            Capsule().fill(.white.opacity(0.12)).overlay(alignment: .leading) {
                Capsule().fill(hot ? AnyShapeStyle(Look.coral) : AnyShapeStyle(Look.accent)).frame(width: g.size.width * min(max(value, 0), 1))
            }
        }.frame(height: 5).animation(.easeOut(duration: 0.4), value: value)
    }
}

/// The last minute of processor use, newest at the right.
private struct Spark: View {
    let values: [Double]
    var body: some View {
        HStack(alignment: .bottom, spacing: 1.5) {
            ForEach(0..<StatsService.historyLength, id: \.self) { i in
                let k = i - (StatsService.historyLength - values.count)
                Capsule().fill(k >= 0 ? AnyShapeStyle(Look.accent) : AnyShapeStyle(.white.opacity(0.12)))
                    .frame(height: k >= 0 ? max(2, 14 * values[k]) : 2)
            }
        }.frame(height: 14, alignment: .bottom).environment(\.layoutDirection, .leftToRight)
    }
}
