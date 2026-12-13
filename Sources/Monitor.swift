import Foundation
import SwiftUI

@MainActor
final class Monitor: ObservableObject {
    nonisolated static let historyLength = 60

    let info = SystemInfo.load()

    @Published var interval: Double = 1 { didSet { restartTimer() } }
    @Published var paused = false

    @Published private(set) var cpu = CPUSample()
    @Published private(set) var mem = MemorySample()
    @Published private(set) var disks: [DiskSample] = []
    @Published private(set) var nets: [NetSample] = []
    @Published private(set) var gpu: GPUSample?
    @Published private(set) var hist: [String: [Double]] = [:]
    @Published private(set) var temps = TempSample()
    @Published private(set) var battery: BatterySample?
    @Published private(set) var batHistory: [BatteryPoint] = []
    @Published private(set) var powerSince: Date?
    private var lastBatPoint = Date.distantPast
    @Published private(set) var thermal = ProcessInfo.processInfo.thermalState

    enum FreqState: Equatable { case off, starting, running, failed(String) }
    @Published private(set) var freqState: FreqState = .off
    @Published private(set) var pm: PMSample?
    private let pmRunner = PowerMetricsRunner()
    /// Однажды включив частоты, при следующих запусках запрашиваем права сразу.
    private var freqAutoStart: Bool {
        get { UserDefaults.standard.bool(forKey: "freqAutoStart") }
        set { UserDefaults.standard.set(newValue, forKey: "freqAutoStart") }
    }

    private let cpuSampler = CPUSampler()
    private let diskSampler = DiskSampler()
    private let netSampler = NetSampler()
    private let tempSampler = TempSampler()
    private var timer: Timer?

    init() {
        tick(force: true)
        restartTimer()
        pmRunner.onSample = { [weak self] s in
            guard let self else { return }
            self.pm = s
            if self.freqState != .running { self.freqState = .running; self.freqAutoStart = true }
        }
        pmRunner.onEnd = { [weak self] msg in
            guard let self, self.freqState != .off else { return }
            self.pm = nil
            if let msg { self.freqState = .failed(msg); self.freqAutoStart = false } else { self.freqState = .off }
        }
        if freqAutoStart { startFrequencies() }

        if battery != nil {
            DispatchQueue.global(qos: .utility).async { [weak self] in
                let log = BatteryLog.load()
                DispatchQueue.main.async { [weak self] in
                    guard let self else { return }
                    let cutoff = Date().addingTimeInterval(-13 * 3600)
                    self.batHistory = log.filter { $0.date > cutoff } + self.batHistory
                    if self.powerSince == nil { self.powerSince = BatteryLog.lastSwitch(log) }
                }
            }
        }
    }

    /// Датчик температуры есть только у встроенного SSD (NAND).
    func diskTemp(_ d: DiskSample) -> Double? {
        d.interconnect == "Apple Fabric" ? temps.ssd : nil
    }

    func startFrequencies() {
        guard freqState != .starting && freqState != .running else { return }
        freqState = .starting
        pmRunner.start()
    }

    /// Удалить разрешение sudo: частоты выключаются, при следующем включении снова спросят пароль.
    func revokeFrequencyPermission() {
        stopFrequencies()
        PowerMetricsRunner.removeRule { _ in }
    }

    func stopFrequencies() {
        freqAutoStart = false
        freqState = .off
        pm = nil
        pmRunner.stop()
    }

    func series(_ key: String) -> [Double] {
        hist[key] ?? Array(repeating: 0, count: Self.historyLength)
    }

    private func restartTimer() {
        timer?.invalidate()
        let t = Timer(timeInterval: interval, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.tick() }
        }
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }

    private func tick(force: Bool = false) {
        if paused && !force { return }
        var h = hist
        func push(_ key: String, _ v: Double) {
            var a = h[key] ?? Array(repeating: 0, count: Self.historyLength)
            a.append(v)
            if a.count > Self.historyLength { a.removeFirst(a.count - Self.historyLength) }
            h[key] = a
        }

        let c = cpuSampler.sample()
        push("cpu", c.total * 100)
        push("cpu.sys", c.system * 100)
        for (i, v) in c.perCore.enumerated() { push("core\(i)", v * 100) }

        let m = sampleMemory(info)
        push("mem", Double(m.used))

        let d = diskSampler.sample()
        for disk in d {
            push("disk.\(disk.id).active", disk.active * 100)
            push("disk.\(disk.id).read", disk.readBps)
            push("disk.\(disk.id).write", disk.writeBps)
        }

        let n = netSampler.sample()
        for net in n {
            push("net.\(net.id).send", net.sendBits)
            push("net.\(net.id).recv", net.recvBits)
        }

        let g = sampleGPU()
        if let g {
            push("gpu", g.device * 100)
            push("gpu.renderer", g.renderer * 100)
            push("gpu.tiler", g.tiler * 100)
        }

        let t = tempSampler.sample()
        if let v = t.cpu { push("temp.cpu", v) }
        if let v = t.gpu { push("temp.gpu", v) }
        if let p = pm, let f = p.avgFreq { push("freq.cpu", f) }

        let b = sampleBattery()
        if let b {
            push("bat.load", b.systemWatts ?? abs(b.batteryWatts))
            let switched = battery.map { $0.external != b.external } ?? false
            if switched { powerSince = Date() }
            if switched || Date().timeIntervalSince(lastBatPoint) >= 60 {
                lastBatPoint = Date()
                let cutoff = Date().addingTimeInterval(-13 * 3600)
                batHistory = batHistory.filter { $0.date > cutoff } + [BatteryPoint(date: Date(), percent: b.percent, onAC: b.external)]
            }
        }

        cpu = c; mem = m; disks = d; nets = n; gpu = g; temps = t; battery = b
        thermal = ProcessInfo.processInfo.thermalState
        hist = h
    }
}

// MARK: - Formatting

enum Fmt {
    static func num(_ v: Double, _ digits: Int = 1) -> String {
        v.formatted(.number.precision(.fractionLength(digits)).grouping(.never))
    }

    static func bytes(_ b: Double, digits: Int = 1) -> String {
        let units = ["Б", "КБ", "МБ", "ГБ", "ТБ"]
        var v = b, i = 0
        while v >= 1024 && i < units.count - 1 { v /= 1024; i += 1 }
        return "\(num(v, i == 0 ? 0 : digits)) \(units[i])"
    }
    static func bytes(_ b: UInt64, digits: Int = 1) -> String { bytes(Double(b), digits: digits) }

    static func byteRate(_ b: Double) -> String { bytes(b) + "/с" }

    static func bits(_ b: Double) -> String {
        let units = ["бит/с", "Кбит/с", "Мбит/с", "Гбит/с"]
        var v = b, i = 0
        while v >= 1000 && i < units.count - 1 { v /= 1000; i += 1 }
        return "\(num(v, i == 0 ? 0 : 1)) \(units[i])"
    }

    static func temp(_ c: Double?) -> String { c.map { "\(Int($0.rounded())) °C" } ?? "—" }

    static func ghz(_ hz: Double?) -> String {
        guard let hz, hz > 0 else { return "—" }
        return hz >= 1e9 ? "\(num(hz / 1e9, 2)) ГГц" : "\(Int((hz / 1e6).rounded())) МГц"
    }

    static func watts(_ w: Double?) -> String { w.map { "\(num($0, 2)) Вт" } ?? "—" }

    static func thermal(_ s: ProcessInfo.ThermalState) -> String {
        switch s {
        case .nominal: return "Нормальное"
        case .fair: return "Повышенное"
        case .serious: return "Высокое"
        case .critical: return "Критическое"
        @unknown default: return "—"
        }
    }

    static func duration(_ seconds: TimeInterval) -> String {
        let m = Int(seconds) / 60
        return String(format: "%d:%02d", m / 60, m % 60)
    }

    static func count(_ v: UInt64) -> String { v.formatted(.number.grouping(.automatic)) }

    static func pct(_ fraction: Double) -> String { "\(Int((fraction * 100).rounded()))%" }

    static func uptime(since date: Date) -> String {
        let s = Int(Date().timeIntervalSince(date))
        return String(format: "%d:%02d:%02d:%02d", s / 86400, (s / 3600) % 24, (s / 60) % 60, s % 60)
    }

    static func window(_ interval: Double) -> String {
        let secs = Int(Double(Monitor.historyLength) * interval)
        if secs >= 120 && secs % 60 == 0 { return "\(secs / 60) мин" }
        return "\(secs) с"
    }

    /// Ближайшее «красивое» значение шкалы ≥ x (1, 2, 5 × 10ⁿ).
    static func niceCeil(_ x: Double, minimum: Double) -> Double {
        let v = max(x, minimum)
        let p = pow(10, floor(log10(v)))
        for m in [1.0, 2.0, 5.0, 10.0] where m * p >= v { return m * p }
        return 10 * p
    }
}
