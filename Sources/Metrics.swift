import Foundation
import Darwin
import IOKit
import SystemConfiguration

// MARK: - Low-level helpers

func sysctlString(_ name: String) -> String? {
    var size = 0
    guard sysctlbyname(name, nil, &size, nil, 0) == 0, size > 0 else { return nil }
    var buf = [UInt8](repeating: 0, count: size)
    guard sysctlbyname(name, &buf, &size, nil, 0) == 0 else { return nil }
    return String(decoding: buf.prefix { $0 != 0 }, as: UTF8.self)
}

func sysctlInt(_ name: String) -> Int? {
    var v: Int64 = 0
    var size = MemoryLayout<Int64>.size
    guard sysctlbyname(name, &v, &size, nil, 0) == 0 else { return nil }
    return size == 4 ? Int(Int32(truncatingIfNeeded: v)) : Int(v)
}

func ioProp(_ entry: io_registry_entry_t, _ key: String) -> Any? {
    IORegistryEntryCreateCFProperty(entry, key as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue()
}

private func u64(_ any: Any?) -> UInt64 { (any as? NSNumber)?.uint64Value ?? 0 }

// MARK: - Static system info

struct SystemInfo {
    let cpuModel: String
    let logicalCPUs: Int
    let physicalCPUs: Int
    let pCores: Int?
    let eCores: Int?
    let l1d: Int?
    let l2: Int?
    let memTotal: UInt64
    let pageSize: UInt64
    let bootTime: Date
    let arch: String

    static func load() -> SystemInfo {
        var tv = timeval()
        var size = MemoryLayout<timeval>.size
        sysctlbyname("kern.boottime", &tv, &size, nil, 0)
        let levels = sysctlInt("hw.nperflevels") ?? 1
        return SystemInfo(
            cpuModel: sysctlString("machdep.cpu.brand_string") ?? "Неизвестный процессор",
            logicalCPUs: sysctlInt("hw.logicalcpu") ?? ProcessInfo.processInfo.processorCount,
            physicalCPUs: sysctlInt("hw.physicalcpu") ?? ProcessInfo.processInfo.processorCount,
            pCores: levels > 1 ? sysctlInt("hw.perflevel0.physicalcpu") : nil,
            eCores: levels > 1 ? sysctlInt("hw.perflevel1.physicalcpu") : nil,
            l1d: sysctlInt("hw.perflevel0.l1dcachesize") ?? sysctlInt("hw.l1dcachesize"),
            l2: sysctlInt("hw.perflevel0.l2cachesize") ?? sysctlInt("hw.l2cachesize"),
            memTotal: UInt64(sysctlInt("hw.memsize") ?? 0),
            pageSize: UInt64(sysctlInt("hw.pagesize") ?? 16384),
            bootTime: Date(timeIntervalSince1970: Double(tv.tv_sec) + Double(tv.tv_usec) / 1e6),
            arch: sysctlString("hw.machine") ?? "—"
        )
    }

    /// На Apple Silicon эффективные ядра идут первыми.
    func coreKind(_ index: Int) -> String? {
        guard let e = eCores, pCores != nil else { return nil }
        return index < e ? "E" : "P"
    }
}

// MARK: - CPU

struct CPUSample {
    var total = 0.0, user = 0.0, system = 0.0
    var perCore: [Double] = []
    var processes = 0
    var load: (Double, Double, Double) = (0, 0, 0)
}

final class CPUSampler {
    private struct Ticks { var user: UInt32, system: UInt32, idle: UInt32, nice: UInt32 }
    private var prev: [Ticks] = []

    func sample() -> CPUSample {
        var out = CPUSample()
        var numCPU: natural_t = 0
        var info: processor_info_array_t?
        var infoCount: mach_msg_type_number_t = 0
        guard host_processor_info(mach_host_self(), PROCESSOR_CPU_LOAD_INFO, &numCPU, &info, &infoCount) == KERN_SUCCESS,
              let info else { return out }
        defer {
            vm_deallocate(mach_task_self_, vm_address_t(UInt(bitPattern: info)),
                          vm_size_t(Int(infoCount) * MemoryLayout<integer_t>.stride))
        }
        var cur: [Ticks] = []
        for i in 0..<Int(numCPU) {
            let b = i * Int(CPU_STATE_MAX)
            cur.append(Ticks(user: UInt32(bitPattern: info[b + Int(CPU_STATE_USER)]),
                             system: UInt32(bitPattern: info[b + Int(CPU_STATE_SYSTEM)]),
                             idle: UInt32(bitPattern: info[b + Int(CPU_STATE_IDLE)]),
                             nice: UInt32(bitPattern: info[b + Int(CPU_STATE_NICE)])))
        }
        if prev.count == cur.count {
            var tUser = 0.0, tSys = 0.0, tAll = 0.0
            for (p, c) in zip(prev, cur) {
                let u = Double(c.user &- p.user) + Double(c.nice &- p.nice)
                let s = Double(c.system &- p.system)
                let idle = Double(c.idle &- p.idle)
                let all = u + s + idle
                out.perCore.append(all > 0 ? (u + s) / all : 0)
                tUser += u; tSys += s; tAll += all
            }
            if tAll > 0 { out.user = tUser / tAll; out.system = tSys / tAll; out.total = out.user + out.system }
        } else {
            out.perCore = Array(repeating: 0, count: cur.count)
        }
        prev = cur

        var loads = [Double](repeating: 0, count: 3)
        if getloadavg(&loads, 3) == 3 { out.load = (loads[0], loads[1], loads[2]) }
        out.processes = Int(proc_listallpids(nil, 0))
        return out
    }
}

// MARK: - Memory

struct MemorySample {
    var total: UInt64 = 0
    var app: UInt64 = 0, wired: UInt64 = 0, compressed: UInt64 = 0
    var cached: UInt64 = 0, free: UInt64 = 0
    var swapUsed: UInt64 = 0, swapTotal: UInt64 = 0
    var pressure: Int? = nil   // 0…100
    var used: UInt64 { app + wired + compressed }
    var available: UInt64 { total > used ? total - used : 0 }
}

func sampleMemory(_ info: SystemInfo) -> MemorySample {
    var m = MemorySample(total: info.memTotal)
    var stats = vm_statistics64()
    var count = mach_msg_type_number_t(MemoryLayout<vm_statistics64_data_t>.size / MemoryLayout<integer_t>.size)
    let kr = withUnsafeMutablePointer(to: &stats) {
        $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
            host_statistics64(mach_host_self(), HOST_VM_INFO64, $0, &count)
        }
    }
    if kr == KERN_SUCCESS {
        let ps = info.pageSize
        let internalPages = UInt64(stats.internal_page_count), purgeable = UInt64(stats.purgeable_count)
        m.app = (internalPages > purgeable ? internalPages - purgeable : 0) * ps
        m.wired = UInt64(stats.wire_count) * ps
        m.compressed = UInt64(stats.compressor_page_count) * ps
        m.cached = (UInt64(stats.external_page_count) + purgeable) * ps
        m.free = UInt64(stats.free_count) * ps
    }
    var swap = xsw_usage()
    var size = MemoryLayout<xsw_usage>.size
    if sysctlbyname("vm.swapusage", &swap, &size, nil, 0) == 0 {
        m.swapUsed = swap.xsu_used; m.swapTotal = swap.xsu_total
    }
    if let level = sysctlInt("kern.memorystatus_level") { m.pressure = max(0, min(100, 100 - level)) }
    return m
}

// MARK: - Disks

struct DiskSample: Identifiable {
    var id: String { bsd }
    var bsd: String
    var index: Int
    var name: String
    var kind: String
    var interconnect: String
    var size: UInt64
    var removable: Bool
    var readBps = 0.0, writeBps = 0.0
    var active = 0.0          // 0…1
    var responseMs = 0.0
    var totalRead: UInt64 = 0     // с момента загрузки
    var totalWrite: UInt64 = 0
    var volumes: [VolumeInfo] = []

    /// Заполненность: тома APFS одного контейнера делят место, поэтому считаем контейнер один раз.
    var usage: (used: UInt64, total: UInt64)? {
        var seen = Set<UInt64>(), used: UInt64 = 0, total: UInt64 = 0
        for v in volumes where seen.insert(v.total).inserted {
            total += v.total; used += v.used
        }
        return total > 0 ? (used, total) : nil
    }
}

struct VolumeInfo: Identifiable {
    var id: String { mount }
    let name: String
    let mount: String
    let total: UInt64
    let available: UInt64
    var used: UInt64 { total > available ? total - available : 0 }
}

/// Видимые тома (как в Finder) и физический диск, на котором каждый лежит.
final class VolumeMapper {
    private var cache: [String: [VolumeInfo]] = [:]
    private var updatedAt = -1000.0

    func volumes(knownDisks: Set<String>) -> [String: [VolumeInfo]] {
        let now = ProcessInfo.processInfo.systemUptime
        guard now - updatedAt > 5 else { return cache }
        updatedAt = now
        let keys: [URLResourceKey] = [.volumeNameKey, .volumeTotalCapacityKey, .volumeAvailableCapacityForImportantUsageKey,
                                      .volumeAvailableCapacityKey]
        var map: [String: [VolumeInfo]] = [:]
        for url in FileManager.default.mountedVolumeURLs(includingResourceValuesForKeys: keys, options: [.skipHiddenVolumes]) ?? [] {
            guard let rv = try? url.resourceValues(forKeys: Set(keys)), let total = rv.volumeTotalCapacity, total > 0 else { continue }
            var st = statfs()
            guard statfs(url.path, &st) == 0 else { continue }
            let from = withUnsafeBytes(of: st.f_mntfromname) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) }
            guard from.hasPrefix("/dev/"), let disk = Self.physicalDisk(String(from.dropFirst(5)), knownDisks) else { continue }
            // «Доступно» как в Finder: с учётом очищаемого места. Это значение есть только у APFS —
            // для ExFAT, FAT, NTFS и HFS+ macOS возвращает 0, тогда берём обычное свободное место.
            let plain = UInt64(max(rv.volumeAvailableCapacity ?? 0, 0))
            let important = UInt64(max(rv.volumeAvailableCapacityForImportantUsage ?? 0, 0))
            let avail = important > 0 ? max(important, plain) : plain
            map[disk, default: []].append(VolumeInfo(name: rv.volumeName ?? url.lastPathComponent, mount: url.path,
                                                     total: UInt64(total), available: min(avail, UInt64(total))))
        }
        cache = map
        return map
    }

    /// Поднимаемся по дереву IOService от тома (disk3s1s1 → контейнер APFS → disk0s2 → disk0).
    private static func physicalDisk(_ bsd: String, _ known: Set<String>) -> String? {
        var name = bsd
        while true {
            var entry = IOServiceGetMatchingService(kIOMainPortDefault, IOBSDNameMatching(kIOMainPortDefault, 0, name))
            if entry != 0 {
                while entry != 0 {
                    if let b = ioProp(entry, "BSD Name") as? String, known.contains(b) { IOObjectRelease(entry); return b }
                    var parent: io_registry_entry_t = 0
                    let kr = IORegistryEntryGetParentEntry(entry, kIOServicePlane, &parent)
                    IOObjectRelease(entry)
                    entry = kr == KERN_SUCCESS ? parent : 0
                }
                return nil
            }
            // Снимок без своего IOMedia: disk3s1s1 → disk3s1
            guard let r = name.range(of: "s[0-9]+$", options: .regularExpression) else { return nil }
            name.removeSubrange(r)
        }
    }
}

final class DiskSampler {
    private struct Prev { var r, w, rt, wt, ro, wo: UInt64; var t: Double }
    private var prev: [String: Prev] = [:]
    private let volumeMapper = VolumeMapper()

    func sample() -> [DiskSample] {
        var out: [DiskSample] = []
        var iter: io_iterator_t = 0
        guard IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching("IOBlockStorageDriver"), &iter) == KERN_SUCCESS
        else { return [] }
        defer { IOObjectRelease(iter) }
        let now = ProcessInfo.processInfo.systemUptime

        while case let drv = IOIteratorNext(iter), drv != 0 {
            defer { IOObjectRelease(drv) }
            guard let stats = ioProp(drv, "Statistics") as? [String: Any] else { continue }
            var media: io_registry_entry_t = 0
            guard IORegistryEntryGetChildEntry(drv, kIOServicePlane, &media) == KERN_SUCCESS else { continue }
            defer { IOObjectRelease(media) }
            guard let bsd = ioProp(media, "BSD Name") as? String else { continue }
            let size = u64(ioProp(media, "Size"))
            guard size > 0 else { continue }

            var nameBuf = [CChar](repeating: 0, count: 128)
            IORegistryEntryGetName(media, &nameBuf)
            var name = String(decoding: nameBuf.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }, as: UTF8.self)
            if name.hasSuffix(" Media") { name.removeLast(6) }
            var kind = "Диск", interconnect = ""
            var parent: io_registry_entry_t = 0
            if IORegistryEntryGetParentEntry(drv, kIOServicePlane, &parent) == KERN_SUCCESS {
                if let dc = ioProp(parent, "Device Characteristics") as? [String: Any] {
                    if let p = dc["Product Name"] as? String, !p.trimmingCharacters(in: .whitespaces).isEmpty {
                        name = p.trimmingCharacters(in: .whitespaces)
                    }
                    switch dc["Medium Type"] as? String {
                    case "Solid State": kind = "SSD"
                    case "Rotational": kind = "HDD"
                    default: break
                    }
                }
                if let pc = ioProp(parent, "Protocol Characteristics") as? [String: Any] {
                    interconnect = (pc["Physical Interconnect"] as? String) ?? ""
                }
                IOObjectRelease(parent)
            }
            if interconnect == "Virtual Interface" { kind = "Образ диска" }

            let cur = Prev(r: u64(stats["Bytes (Read)"]), w: u64(stats["Bytes (Write)"]),
                           rt: u64(stats["Total Time (Read)"]), wt: u64(stats["Total Time (Write)"]),
                           ro: u64(stats["Operations (Read)"]), wo: u64(stats["Operations (Write)"]), t: now)
            var d = DiskSample(bsd: bsd, index: Int(bsd.dropFirst(4)) ?? 0, name: name, kind: kind,
                               interconnect: interconnect, size: size,
                               removable: (ioProp(media, "Removable") as? Bool) ?? false)
            if let p = prev[bsd], cur.t > p.t {
                let dt = cur.t - p.t
                d.readBps = Double(cur.r &- p.r) / dt
                d.writeBps = Double(cur.w &- p.w) / dt
                let busyNs = Double(cur.rt &- p.rt) + Double(cur.wt &- p.wt)
                d.active = min(1, busyNs / (dt * 1e9))
                let ops = Double(cur.ro &- p.ro) + Double(cur.wo &- p.wo)
                d.responseMs = ops > 0 ? busyNs / ops / 1e6 : 0
            }
            d.totalRead = cur.r
            d.totalWrite = cur.w
            prev[bsd] = cur
            out.append(d)
        }
        let vols = volumeMapper.volumes(knownDisks: Set(out.map(\.bsd)))
        for i in out.indices { out[i].volumes = vols[out[i].bsd] ?? [] }
        return out.sorted { $0.index < $1.index }
    }
}

// MARK: - Network

struct NetSample: Identifiable {
    var id: String { bsd }
    var bsd: String
    var name: String
    var type: String
    var ipv4: [String]
    var ipv6: [String]
    var sendBits = 0.0, recvBits = 0.0
    var totalSent: UInt64 = 0, totalRecv: UInt64 = 0     // байты с момента загрузки
    var packetsOut: UInt64 = 0, packetsIn: UInt64 = 0
    var packetsOutRate = 0.0, packetsInRate = 0.0        // пакетов/с
    var errorsOut: UInt64 = 0, errorsIn: UInt64 = 0
}

final class NetSampler {
    private struct Counters { var o: UInt64, i: UInt64, po: UInt64, pi: UInt64, eo: UInt64, ei: UInt64 }
    private var prev: [String: (c: Counters, t: Double)] = [:]
    private var scInfo: [String: (name: String, type: String)] = [:]
    private var scLoadedAt = -1000.0

    private func refreshSC(_ now: Double) {
        guard now - scLoadedAt > 30 else { return }
        scLoadedAt = now
        var map: [String: (String, String)] = [:]
        for iface in (SCNetworkInterfaceCopyAll() as? [SCNetworkInterface]) ?? [] {
            guard let bsd = SCNetworkInterfaceGetBSDName(iface) as String? else { continue }
            let name = (SCNetworkInterfaceGetLocalizedDisplayName(iface) as String?) ?? bsd
            let raw = (SCNetworkInterfaceGetInterfaceType(iface) as String?) ?? ""
            let type: String
            switch raw {
            case "IEEE80211": type = "Wi-Fi"
            case "Ethernet": type = "Ethernet"
            case "Bluetooth": type = "Bluetooth"
            case "Bridge": type = "Мост"
            default: type = raw
            }
            map[bsd] = (name, type)
        }
        scInfo = map
    }

    func sample() -> [NetSample] {
        let now = ProcessInfo.processInfo.systemUptime
        refreshSC(now)

        // 64-битные счётчики байтов
        var counters: [String: Counters] = [:]
        var mib: [Int32] = [CTL_NET, PF_ROUTE, 0, 0, NET_RT_IFLIST2, 0]
        var len = 0
        if sysctl(&mib, 6, nil, &len, nil, 0) == 0, len > 0 {
            var buf = [UInt8](repeating: 0, count: len)
            if sysctl(&mib, 6, &buf, &len, nil, 0) == 0 {
                buf.withUnsafeBytes { raw in
                    var off = 0
                    while off + MemoryLayout<if_msghdr>.size <= len {
                        let hdr = raw.loadUnaligned(fromByteOffset: off, as: if_msghdr.self)
                        if hdr.ifm_msglen == 0 { break }
                        if Int32(hdr.ifm_type) == RTM_IFINFO2, off + MemoryLayout<if_msghdr2>.size <= len {
                            let h2 = raw.loadUnaligned(fromByteOffset: off, as: if_msghdr2.self)
                            var nb = [CChar](repeating: 0, count: Int(IF_NAMESIZE) + 1)
                            if if_indextoname(UInt32(h2.ifm_index), &nb) != nil {
                                let n = String(decoding: nb.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }, as: UTF8.self)
                                let id = h2.ifm_data
                                counters[n] = Counters(o: id.ifi_obytes, i: id.ifi_ibytes, po: id.ifi_opackets, pi: id.ifi_ipackets,
                                                       eo: id.ifi_oerrors, ei: id.ifi_ierrors)
                            }
                        }
                        off += Int(hdr.ifm_msglen)
                    }
                }
            }
        }

        // Флаги и адреса
        var flags: [String: UInt32] = [:]
        var v4: [String: [String]] = [:], v6: [String: [String]] = [:]
        var ifap: UnsafeMutablePointer<ifaddrs>?
        if getifaddrs(&ifap) == 0 {
            var p = ifap
            while let cur = p {
                let ifa = cur.pointee
                let name = String(cString: ifa.ifa_name)
                flags[name, default: 0] |= ifa.ifa_flags
                if let sa = ifa.ifa_addr, sa.pointee.sa_family == AF_INET || sa.pointee.sa_family == AF_INET6 {
                    var host = [CChar](repeating: 0, count: Int(NI_MAXHOST))
                    if getnameinfo(sa, socklen_t(sa.pointee.sa_len), &host, socklen_t(host.count), nil, 0, NI_NUMERICHOST) == 0 {
                        var s = String(decoding: host.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }, as: UTF8.self)
                        if let pct = s.firstIndex(of: "%") { s = String(s[..<pct]) }
                        if sa.pointee.sa_family == AF_INET { v4[name, default: []].append(s) } else { v6[name, default: []].append(s) }
                    }
                }
                p = ifa.ifa_next
            }
            freeifaddrs(ifap)
        }

        var out: [NetSample] = []
        for (bsd, info) in scInfo {
            let f = flags[bsd] ?? 0
            let running = f & UInt32(IFF_UP) != 0 && f & UInt32(IFF_RUNNING) != 0
            let a4 = v4[bsd] ?? []
            let a6 = v6[bsd] ?? []
            let hasAddr = !a4.isEmpty || a6.contains { !$0.lowercased().hasPrefix("fe80") }
            guard running, hasAddr, let c = counters[bsd] else { continue }
            var s = NetSample(bsd: bsd, name: info.name, type: info.type, ipv4: a4, ipv6: a6)
            s.totalSent = c.o; s.totalRecv = c.i
            s.packetsOut = c.po; s.packetsIn = c.pi
            s.errorsOut = c.eo; s.errorsIn = c.ei
            if let pr = prev[bsd], now > pr.t {
                let dt = now - pr.t
                s.sendBits = Double(c.o &- pr.c.o) * 8 / dt
                s.recvBits = Double(c.i &- pr.c.i) * 8 / dt
                s.packetsOutRate = Double(c.po &- pr.c.po) / dt
                s.packetsInRate = Double(c.pi &- pr.c.pi) / dt
            }
            prev[bsd] = (c, now)
            out.append(s)
        }
        return out.sorted { $0.bsd.localizedStandardCompare($1.bsd) == .orderedAscending }
    }
}

// MARK: - GPU

struct GPUSample {
    var name = "GPU"
    var cores: Int? = nil
    var device = 0.0, renderer = 0.0, tiler = 0.0   // 0…1
    var memInUse: UInt64 = 0, memAlloc: UInt64 = 0
}

func sampleGPU() -> GPUSample? {
    var iter: io_iterator_t = 0
    guard IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching("IOAccelerator"), &iter) == KERN_SUCCESS
    else { return nil }
    defer { IOObjectRelease(iter) }
    while case let e = IOIteratorNext(iter), e != 0 {
        defer { IOObjectRelease(e) }
        guard let ps = ioProp(e, "PerformanceStatistics") as? [String: Any] else { continue }
        var g = GPUSample()
        g.name = (ioProp(e, "model") as? String) ?? "GPU"
        g.cores = (ioProp(e, "gpu-core-count") as? NSNumber)?.intValue
        g.device = Double(u64(ps["Device Utilization %"])) / 100
        g.renderer = Double(u64(ps["Renderer Utilization %"])) / 100
        g.tiler = Double(u64(ps["Tiler Utilization %"])) / 100
        g.memInUse = u64(ps["In use system memory"])
        g.memAlloc = u64(ps["Alloc system memory"])
        return g
    }
    return nil
}
