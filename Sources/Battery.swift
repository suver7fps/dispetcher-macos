import Foundation
import IOKit

struct BatterySample {
    var percent = 0
    var external = false          // подключено питание
    var charging = false
    var fullyCharged = false
    var minutesToEmpty: Int?
    var minutesToFull: Int?
    var cycles = 0
    var designCycles: Int?
    var rawCurrent = 0            // мА·ч
    var rawMax = 0
    var design = 0
    var voltage = 0.0             // В
    var amperage = 0.0            // мА (+ заряд, − разряд)
    var systemWatts: Double?      // потребление всей системы
    var adapterWatts: Int?
    var adapterVolts: Double?
    var temperature: Double?
    var chip: String?

    var health: Double? { design > 0 && rawMax > 0 ? Double(rawMax) / Double(design) : nil }
    var batteryWatts: Double { voltage * amperage / 1000 }

    var status: String {
        if fullyCharged && external { return "Полностью заряжен" }
        if charging { return "Заряжается" }
        if external { return "Аккумулятор не заряжается" }
        return "Работа от аккумулятора"
    }
}

func sampleBattery() -> BatterySample? {
    let svc = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("AppleSmartBattery"))
    guard svc != 0 else { return nil }
    defer { IOObjectRelease(svc) }
    var ref: Unmanaged<CFMutableDictionary>?
    guard IORegistryEntryCreateCFProperties(svc, &ref, kCFAllocatorDefault, 0) == KERN_SUCCESS,
          let p = ref?.takeRetainedValue() as? [String: Any],
          (p["BatteryInstalled"] as? Bool) ?? true else { return nil }
    let bd = p["BatteryData"] as? [String: Any] ?? [:]
    func int(_ k: String) -> Int? { ((p[k] ?? bd[k]) as? NSNumber)?.intValue }
    func time(_ k: String) -> Int? { int(k).flatMap { $0 > 0 && $0 < 65535 ? $0 : nil } }

    var b = BatterySample()
    b.percent = int("CurrentCapacity") ?? 0
    b.external = (p["ExternalConnected"] as? Bool) ?? false
    b.charging = (p["IsCharging"] as? Bool) ?? false
    b.fullyCharged = (p["FullyCharged"] as? Bool) ?? false
    b.minutesToEmpty = b.external ? nil : time("AvgTimeToEmpty") ?? time("TimeRemaining")
    b.minutesToFull = b.charging ? time("AvgTimeToFull") : nil
    b.cycles = int("CycleCount") ?? 0
    b.designCycles = int("DesignCycleCount9C")
    b.rawCurrent = int("AppleRawCurrentCapacity") ?? 0
    b.rawMax = int("AppleRawMaxCapacity") ?? 0
    b.design = int("DesignCapacity") ?? 0
    b.voltage = Double(int("Voltage") ?? 0) / 1000
    b.amperage = Double(Int64(truncatingIfNeeded: (p["InstantAmperage"] as? NSNumber)?.int64Value
                                                  ?? (p["Amperage"] as? NSNumber)?.int64Value ?? 0))
    if let t = p["PowerTelemetryData"] as? [String: Any], let load = (t["SystemLoad"] as? NSNumber)?.doubleValue, load > 0 {
        b.systemWatts = load / 1000
    }
    if let a = p["AdapterDetails"] as? [String: Any], b.external {
        b.adapterWatts = (a["Watts"] as? NSNumber)?.intValue
        b.adapterVolts = (a["AdapterVoltage"] as? NSNumber).map { $0.doubleValue / 1000 }
    }
    if let t = int("Temperature"), t > 0 { b.temperature = Double(t) / 100 }   // в сотых °C
    b.chip = p["DeviceName"] as? String
    return b
}

/// История заряда: прошлое берём из журнала `pmset -g log`, дальше дописываем сами.
struct BatteryPoint { let date: Date; let percent: Int; let onAC: Bool }

enum BatteryLog {
    static func load() -> [BatteryPoint] {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/pmset")
        p.arguments = ["-g", "log"]
        let out = Pipe()
        p.standardOutput = out
        p.standardError = FileHandle.nullDevice
        guard (try? p.run()) != nil else { return [] }
        let data = out.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()

        let re = try! NSRegularExpression(pattern: #"^(\d{4}-\d\d-\d\d \d\d:\d\d:\d\d [+-]\d{4}) .*Using (AC|Batt) ?\(Charge: ?(\d+)[%)]"#)  // pmset обрезает длинные строки — берём только целые числа
        let df = DateFormatter()
        df.locale = Locale(identifier: "en_US_POSIX")
        df.dateFormat = "yyyy-MM-dd HH:mm:ss Z"
        var points: [BatteryPoint] = []
        for line in String(decoding: data, as: UTF8.self).split(separator: "\n") where line.contains("Using ") {
            let s = String(line)
            guard let m = re.firstMatch(in: s, range: NSRange(s.startIndex..., in: s)),
                  let d = Range(m.range(at: 1), in: s).flatMap({ df.date(from: String(s[$0])) }),
                  let src = Range(m.range(at: 2), in: s).map({ String(s[$0]) }),
                  let pct = Range(m.range(at: 3), in: s).flatMap({ Int(s[$0]) }) else { continue }
            points.append(BatteryPoint(date: d, percent: pct, onAC: src == "AC"))
        }
        return points.sorted { $0.date < $1.date }
    }

    /// Момент последнего переключения источника питания (на сеть или на аккумулятор).
    static func lastSwitch(_ pts: [BatteryPoint]) -> Date? {
        guard pts.count > 1 else { return nil }
        for i in stride(from: pts.count - 1, to: 0, by: -1) where pts[i].onAC != pts[i - 1].onAC {
            return pts[i].date
        }
        return nil
    }
}
