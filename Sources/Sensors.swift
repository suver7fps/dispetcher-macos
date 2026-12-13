import Foundation
import IOKit

// MARK: - Temperatures (SMC + HID, без прав администратора)

struct TempSample {
    var cpu: Double?        // средняя по датчикам ЦП
    var cpuMax: Double?     // горячая точка ЦП
    var pCores: Double?
    var eCores: Double?
    var gpu: Double?
    var gpuMax: Double?
    var ssd: Double?        // встроенный NAND
    var battery: Double?
}

/// Чтение датчиков температуры из AppleSMC.
final class SMC {
    private struct KeyDataVer { var major: UInt8 = 0, minor: UInt8 = 0, build: UInt8 = 0, reserved: UInt8 = 0; var release: UInt16 = 0 }
    private struct PLimit { var version: UInt16 = 0, length: UInt16 = 0; var cpu: UInt32 = 0, gpu: UInt32 = 0, mem: UInt32 = 0 }
    private struct KeyInfo { var dataSize: UInt32 = 0; var dataType: UInt32 = 0; var dataAttributes: UInt8 = 0; var pad: (UInt8, UInt8, UInt8) = (0, 0, 0) }
    /// Должна совпадать с SMCKeyData_t ядра (80 байт).
    private struct KeyData {
        var key: UInt32 = 0
        var vers = KeyDataVer()
        var pLimit = PLimit()
        var keyInfo = KeyInfo()
        var result: UInt8 = 0, status: UInt8 = 0, data8: UInt8 = 0
        var data32: UInt32 = 0
        var bytes: (UInt64, UInt64, UInt64, UInt64) = (0, 0, 0, 0)
    }

    struct Key { let name: String; let code: UInt32; let type: UInt32; let size: UInt32 }

    private var conn: io_connect_t = 0

    init?() {
        let svc = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("AppleSMC"))
        guard svc != 0 else { return nil }
        defer { IOObjectRelease(svc) }
        guard IOServiceOpen(svc, mach_task_self_, 0, &conn) == KERN_SUCCESS,
              MemoryLayout<KeyData>.stride == 80 else { return nil }
    }
    deinit { if conn != 0 { IOServiceClose(conn) } }

    static func fourcc(_ s: String) -> UInt32 { s.utf8.reduce(0) { $0 << 8 | UInt32($1) } }
    static func string(_ v: UInt32) -> String {
        String(decoding: [24, 16, 8, 0].map { UInt8((v >> $0) & 0xff) }, as: UTF8.self)
    }

    private func call(_ input: inout KeyData) -> KeyData? {
        var out = KeyData()
        var size = MemoryLayout<KeyData>.stride
        let r = IOConnectCallStructMethod(conn, 2, &input, MemoryLayout<KeyData>.stride, &out, &size)
        return r == KERN_SUCCESS && out.result == 0 ? out : nil
    }

    private func info(_ code: UInt32) -> KeyInfo? {
        var i = KeyData(); i.key = code; i.data8 = 9
        return call(&i)?.keyInfo
    }

    private func raw(_ key: Key) -> [UInt8]? {
        var i = KeyData(); i.key = key.code; i.keyInfo.dataSize = key.size; i.data8 = 5
        guard var o = call(&i) else { return nil }
        return withUnsafeBytes(of: &o.bytes) { Array($0.prefix(Int(key.size))) }
    }

    /// Все температурные ключи с поддерживаемым типом, чьё имя начинается с одного из префиксов.
    func temperatureKeys(prefixes: [String]) -> [Key] {
        guard let count = info(Self.fourcc("#KEY")).flatMap({ _ in
            raw(Key(name: "#KEY", code: Self.fourcc("#KEY"), type: 0, size: 4))
        }).map({ $0.reduce(0) { $0 << 8 | Int($1) } }) else { return [] }
        var keys: [Key] = []
        for idx in 0..<count {
            var i = KeyData(); i.data8 = 8; i.data32 = UInt32(idx)
            guard let o = call(&i) else { continue }
            let name = Self.string(o.key)
            guard prefixes.contains(where: { name.hasPrefix($0) }), let ki = info(o.key) else { continue }
            let type = Self.string(ki.dataType)
            guard (type == "flt " && ki.dataSize == 4) || (type == "sp78" && ki.dataSize == 2) else { continue }
            keys.append(Key(name: name, code: o.key, type: ki.dataType, size: ki.dataSize))
        }
        return keys
    }

    func value(_ key: Key) -> Double? {
        guard let b = raw(key) else { return nil }
        let v: Double
        if Self.string(key.type) == "flt " {
            v = Double(b.withUnsafeBytes { $0.loadUnaligned(as: Float.self) })
        } else {
            v = Double(Int16(bitPattern: UInt16(b[0]) << 8 | UInt16(b[1]))) / 256
        }
        // Отбрасываем выключенные/неисправные датчики.
        return (5...130).contains(v) ? v : nil
    }
}

// Приватный API IOHID: так же датчики читают «Мониторинг системы» и сторонние утилиты.
@_silgen_name("IOHIDEventSystemClientCreate") private func IOHIDEventSystemClientCreate(_ a: CFAllocator?) -> Unmanaged<AnyObject>?
@_silgen_name("IOHIDEventSystemClientSetMatching") private func IOHIDEventSystemClientSetMatching(_ c: AnyObject, _ m: CFDictionary) -> Int32
@_silgen_name("IOHIDEventSystemClientCopyServices") private func IOHIDEventSystemClientCopyServices(_ c: AnyObject) -> Unmanaged<CFArray>?
@_silgen_name("IOHIDServiceClientCopyProperty") private func IOHIDServiceClientCopyProperty(_ s: AnyObject, _ k: CFString) -> Unmanaged<AnyObject>?
@_silgen_name("IOHIDServiceClientCopyEvent") private func IOHIDServiceClientCopyEvent(_ s: AnyObject, _ t: Int64, _ a: Int32, _ b: Int64) -> Unmanaged<AnyObject>?
@_silgen_name("IOHIDEventGetFloatValue") private func IOHIDEventGetFloatValue(_ e: AnyObject, _ f: Int32) -> Double

final class HIDThermal {
    private let client: AnyObject?
    private let kTemperature: Int64 = 15

    init() {
        client = IOHIDEventSystemClientCreate(kCFAllocatorDefault)?.takeRetainedValue()
        if let client {
            _ = IOHIDEventSystemClientSetMatching(client, ["PrimaryUsagePage": 0xff00, "PrimaryUsage": 5] as CFDictionary)
        }
    }

    /// Имя датчика → температура.
    func read() -> [(String, Double)] {
        guard let client,
              let services = IOHIDEventSystemClientCopyServices(client)?.takeRetainedValue() as? [AnyObject] else { return [] }
        var out: [(String, Double)] = []
        for s in services {
            guard let name = IOHIDServiceClientCopyProperty(s, "Product" as CFString)?.takeRetainedValue() as? String,
                  let e = IOHIDServiceClientCopyEvent(s, kTemperature, 0, 0)?.takeRetainedValue() else { continue }
            let v = IOHIDEventGetFloatValue(e, Int32(kTemperature << 16))
            if (5...130).contains(v) { out.append((name, v)) }
        }
        return out
    }
}

final class TempSampler {
    private let smc = SMC()
    private let hid = HIDThermal()
    private var pKeys: [SMC.Key] = [], eKeys: [SMC.Key] = [], cpuKeys: [SMC.Key] = [], gpuKeys: [SMC.Key] = []

    init() {
        guard let smc else { return }
        let all = smc.temperatureKeys(prefixes: ["Tp", "Te", "Tg", "TC", "TG"])
        pKeys = all.filter { $0.name.hasPrefix("Tp") }
        eKeys = all.filter { $0.name.hasPrefix("Te") }
        // Apple Silicon: Tp/Te — ядра, Tg — GPU. Intel: TC* — ЦП, TG* — GPU.
        cpuKeys = pKeys + eKeys + all.filter { $0.name.hasPrefix("TC") }
        gpuKeys = all.filter { $0.name.hasPrefix("Tg") || $0.name.hasPrefix("TG") }
    }

    private func stats(_ keys: [SMC.Key]) -> (avg: Double, max: Double)? {
        guard let smc else { return nil }
        let v = keys.compactMap { smc.value($0) }
        guard !v.isEmpty else { return nil }
        return (v.reduce(0, +) / Double(v.count), v.max()!)
    }

    func sample() -> TempSample {
        var t = TempSample()
        if let c = stats(cpuKeys) { t.cpu = c.avg; t.cpuMax = c.max }
        t.pCores = stats(pKeys)?.avg
        t.eCores = stats(eKeys)?.avg
        if let g = stats(gpuKeys) { t.gpu = g.avg; t.gpuMax = g.max }

        let hid = hid.read()
        t.ssd = hid.first { $0.0.hasPrefix("NAND") }?.1
        let bat = hid.filter { $0.0.hasPrefix("gas gauge") }.map(\.1)
        if !bat.isEmpty { t.battery = bat.reduce(0, +) / Double(bat.count) }
        if t.cpu == nil {  // запасной вариант: датчики кристалла PMU
            let die = hid.filter { $0.0.contains("tdie") }.map(\.1)
            if !die.isEmpty { t.cpu = die.reduce(0, +) / Double(die.count); t.cpuMax = die.max() }
        }
        return t
    }
}

// MARK: - Frequencies (powermetrics, нужны права администратора)

struct PMSample {
    struct Cluster { let name: String; let freq: Double; let active: Double }
    var coreFreq: [Int: Double] = [:]     // Гц
    var coreActive: [Int: Double] = [:]   // 0…1
    var clusters: [Cluster] = []
    var gpuFreq: Double?
    var gpuActive: Double?
    var cpuWatts: Double?
    var gpuWatts: Double?
    var packageWatts: Double?

    /// Средняя частота активных ядер (взвешенная по загрузке).
    var avgFreq: Double? {
        var num = 0.0, den = 0.0
        for (i, f) in coreFreq where f > 0 {
            let a = max(coreActive[i] ?? 0, 0.001)
            num += f * a; den += a
        }
        return den > 0 ? num / den : nil
    }
}

/// Запускает /usr/bin/powermetrics от root (через системный запрос пароля)
/// и читает его вывод из именованного канала. Когда приложение закрывается,
/// канал рвётся и powermetrics завершается сам.
final class PowerMetricsRunner {
    var onSample: ((PMSample) -> Void)?
    var onEnd: ((String?) -> Void)?

    private var fifo = ""
    private var stopRequested = false

    func start(intervalMs: Int) {
        stopRequested = false
        fifo = NSTemporaryDirectory() + "perfmonitor-\(getpid()).fifo"
        unlink(fifo)
        guard mkfifo(fifo, 0o600) == 0 else { finish("Не удалось создать канал для powermetrics"); return }

        let reader = Thread { [weak self] in self?.readLoop() }
        reader.start()

        let cmd = "/usr/bin/powermetrics --samplers cpu_power,gpu_power -i \(intervalMs) -f plist > "
        let script = """
        do shell script ("\(cmd)" & quoted form of "\(fifo)" & " 2>/dev/null &") ¬
          with prompt "Приложению «Диспетчер» нужны права администратора, чтобы показывать частоты процессора и GPU (через powermetrics)." ¬
          with administrator privileges
        """
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
        p.arguments = ["-e", script]
        let err = Pipe()
        p.standardError = err
        p.standardOutput = FileHandle.nullDevice
        p.terminationHandler = { [weak self] proc in
            guard proc.terminationStatus != 0, let self else { return }
            let text = String(decoding: err.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
            self.unblockReader()
            self.finish(text.contains("-128") ? "Запрос прав отменён" : "Не удалось запустить powermetrics")
        }
        do { try p.run() } catch { unblockReader(); finish("Не удалось запустить osascript") }
    }

    func stop() {
        stopRequested = true
    }

    /// Если пароль не ввели, читатель висит в open(): откроем канал на запись и сразу закроем.
    private func unblockReader() {
        let fd = open(fifo, O_WRONLY | O_NONBLOCK)
        if fd >= 0 { close(fd) }
        unlink(fifo)
    }

    private func finish(_ message: String?) {
        DispatchQueue.main.async { [weak self] in self?.onEnd?(message) }
    }

    private func readLoop() {
        guard let fh = FileHandle(forReadingAtPath: fifo) else { finish("Не удалось открыть канал"); return }
        unlink(fifo)
        var buf = Data()
        var gotData = false
        while !stopRequested {
            let chunk = fh.availableData
            if chunk.isEmpty { break }
            buf.append(chunk)
            while let z = buf.firstIndex(of: 0) {
                let doc = buf.subdata(in: buf.startIndex..<z)
                buf = buf.subdata(in: buf.index(after: z)..<buf.endIndex)
                if let s = Self.parse(doc) {
                    gotData = true
                    DispatchQueue.main.async { [weak self] in self?.onSample?(s) }
                }
            }
        }
        try? fh.close()
        if gotData { finish(stopRequested ? nil : "powermetrics остановлен") }
    }

    private static func num(_ any: Any?) -> Double? { (any as? NSNumber)?.doubleValue }

    static func parse(_ data: Data) -> PMSample? {
        guard let d = (try? PropertyListSerialization.propertyList(from: data, format: nil)) as? [String: Any] else { return nil }
        var s = PMSample()
        let proc = d["processor"] as? [String: Any] ?? [:]
        for cl in proc["clusters"] as? [[String: Any]] ?? [] {
            let name = cl["name"] as? String ?? "?"
            s.clusters.append(.init(name: name, freq: num(cl["freq_hz"]) ?? 0, active: 1 - (num(cl["idle_ratio"]) ?? 1)))
            for c in cl["cpus"] as? [[String: Any]] ?? [] {
                guard let idx = (c["cpu"] as? NSNumber)?.intValue else { continue }
                s.coreFreq[idx] = num(c["freq_hz"]) ?? 0
                s.coreActive[idx] = 1 - (num(c["idle_ratio"]) ?? 1)
            }
        }
        let gpu = d["gpu"] as? [String: Any] ?? [:]
        // freq_hz у GPU бывает в МГц; если 0 — считаем по таблице DVFS (freq в МГц, used_ratio — доля).
        var gf = num(gpu["freq_hz"]) ?? 0
        if gf > 0 && gf < 100_000 { gf *= 1e6 }
        if gf == 0, let states = gpu["dvfm_states"] as? [[String: Any]] {
            var n = 0.0, d = 0.0
            for st in states {
                let f = num(st["freq"]) ?? 0, r = num(st["used_ratio"]) ?? 0
                n += f * r; d += r
            }
            if d > 0 { gf = n / d * (n / d < 100_000 ? 1e6 : 1) }
        }
        s.gpuFreq = gf > 0 ? gf : nil
        s.gpuActive = num(gpu["idle_ratio"]).map { 1 - $0 }
        // Мощность в мВт; в разных версиях macOS ключи лежат в разных местах.
        s.cpuWatts = (num(proc["cpu_power"]) ?? num(d["cpu_power"])).map { $0 / 1000 }
        s.gpuWatts = (num(gpu["gpu_power"]) ?? num(proc["gpu_power"]) ?? num(d["gpu_power"])).map { $0 / 1000 }
        s.packageWatts = (num(proc["combined_power"]) ?? num(d["combined_power"])).map { $0 / 1000 }
        return s
    }
}
