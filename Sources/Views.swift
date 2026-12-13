import SwiftUI

// MARK: - Palette

enum Palette {
    static let cpu = Color(red: 0.07, green: 0.49, blue: 0.82)
    static let mem = Color(red: 0.55, green: 0.07, blue: 0.68)
    static let disk = Color(red: 0.30, green: 0.65, blue: 0.05)
    static let net = Color(red: 0.70, green: 0.36, blue: 0.0)
    static let gpu = Color(red: 0.0, green: 0.55, blue: 0.62)
    static let battery = Color(red: 0.16, green: 0.62, blue: 0.30)
}

// MARK: - Graph

struct GraphView: View {
    enum SecondStyle { case filled, dashed }
    var values: [Double]
    var second: [Double]? = nil
    var secondStyle: SecondStyle = .dashed
    var maxValue: Double = 100
    var color: Color
    var grid = true

    @Environment(\.colorScheme) private var scheme

    var body: some View {
        Canvas { ctx, size in
            let rect = CGRect(origin: .zero, size: size)
            ctx.fill(Path(rect), with: .color(scheme == .dark ? Color.black.opacity(0.25) : .white))

            if grid {
                var g = Path()
                for i in 1..<10 { let y = size.height * CGFloat(i) / 10; g.move(to: .init(x: 0, y: y)); g.addLine(to: .init(x: size.width, y: y)) }
                for i in 1..<20 { let x = size.width * CGFloat(i) / 20; g.move(to: .init(x: x, y: 0)); g.addLine(to: .init(x: x, y: size.height)) }
                ctx.stroke(g, with: .color(color.opacity(0.13)), lineWidth: 0.5)
            }

            func paths(_ v: [Double]) -> (line: Path, area: Path) {
                var line = Path(), area = Path()
                guard v.count > 1, maxValue > 0 else { return (line, area) }
                let step = size.width / CGFloat(v.count - 1)
                area.move(to: .init(x: 0, y: size.height))
                for (i, val) in v.enumerated() {
                    let p = CGPoint(x: CGFloat(i) * step,
                                    y: size.height - CGFloat(min(max(val / maxValue, 0), 1)) * size.height)
                    i == 0 ? line.move(to: p) : line.addLine(to: p)
                    area.addLine(to: p)
                }
                area.addLine(to: .init(x: size.width, y: size.height))
                area.closeSubpath()
                return (line, area)
            }

            let main = paths(values)
            ctx.fill(main.area, with: .color(color.opacity(0.14)))
            ctx.stroke(main.line, with: .color(color), lineWidth: 1.2)

            if let second {
                let s = paths(second)
                switch secondStyle {
                case .filled:
                    ctx.fill(s.area, with: .color(color.opacity(0.32)))
                    ctx.stroke(s.line, with: .color(color.opacity(0.7)), lineWidth: 0.6)
                case .dashed:
                    ctx.stroke(s.line, with: .color(color), style: StrokeStyle(lineWidth: 1.2, dash: [4, 3]))
                }
            }
            ctx.stroke(Path(rect.insetBy(dx: 0.5, dy: 0.5)), with: .color(color), lineWidth: 1)
        }
    }
}

// MARK: - Building blocks

struct PageHeader: View {
    let title: String
    let detail: String
    var body: some View {
        HStack(alignment: .firstTextBaseline) {
            Text(title).font(.system(size: 26, weight: .semibold))
            Spacer()
            Text(detail).font(.system(size: 15)).foregroundStyle(.secondary).lineLimit(1)
        }
        .padding(.bottom, 8)
    }
}

struct GraphCaption: View {
    let left: String
    let right: String
    var body: some View {
        HStack {
            Text(left)
            Spacer()
            Text(right).monospacedDigit()
        }
        .font(.system(size: 11))
        .foregroundStyle(.secondary)
    }
}

struct Stat: Identifiable {
    let id = UUID()
    let label: String
    let value: String
}

struct StatsSection: View {
    let big: [[Stat]]
    let details: [Stat]

    var body: some View {
        HStack(alignment: .top, spacing: 32) {
            Grid(alignment: .leading, horizontalSpacing: 20, verticalSpacing: 12) {
                ForEach(big.indices, id: \.self) { r in
                    GridRow {
                        ForEach(big[r]) { s in
                            // Фиксированная ширина: колонки не «прыгают», когда меняется длина значения
                            // (например, «0 бит/с» → «541,1 Кбит/с»). Длинное значение слегка уменьшается.
                            VStack(alignment: .leading, spacing: 1) {
                                Text(s.label).font(.system(size: 12)).foregroundStyle(.secondary)
                                    .lineLimit(2).fixedSize(horizontal: false, vertical: true)
                                Text(s.value).font(.system(size: 20)).monospacedDigit()
                                    .lineLimit(2).minimumScaleFactor(0.7)
                            }
                            .frame(width: 140, alignment: .leading)
                        }
                    }
                }
            }
            Grid(alignment: .leading, horizontalSpacing: 16, verticalSpacing: 5) {
                ForEach(details) { s in
                    GridRow {
                        Text(s.label).foregroundStyle(.secondary).fixedSize()
                        Text(s.value).textSelection(.enabled)
                    }
                }
            }
            .font(.system(size: 12))
            Spacer(minLength: 0)
        }
        .padding(.top, 14)
    }
}

// MARK: - Sidebar

enum Section: Hashable {
    case cpu, memory, disk(String), network(String), gpu, battery
}

struct SidebarRow: View {
    let title: String
    let lines: [String]
    let values: [Double]
    var second: [Double]? = nil
    var maxValue: Double = 100
    let color: Color
    let selected: Bool

    var body: some View {
        HStack(spacing: 10) {
            GraphView(values: values, second: second, maxValue: maxValue, color: color, grid: false)
                .frame(width: 66, height: 46)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.system(size: 14, weight: .semibold)).lineLimit(1)
                ForEach(lines, id: \.self) {
                    Text($0).font(.system(size: 11.5)).foregroundStyle(.secondary)
                        .lineLimit(1).minimumScaleFactor(0.8).monospacedDigit()
                }
            }
            Spacer(minLength: 0)
        }
        .padding(8)
        .background(RoundedRectangle(cornerRadius: 7)
            .fill(selected ? Color.accentColor.opacity(0.18) : Color.clear))
        .contentShape(Rectangle())
    }
}

struct Sidebar: View {
    @EnvironmentObject var m: Monitor
    @Binding var selection: Section
    @AppStorage("showDiskImages") private var showDiskImages = false

    var body: some View {
        ScrollView {
            VStack(spacing: 2) {
                row(.cpu) {
                    SidebarRow(title: "ЦП",
                               lines: [[Fmt.pct(m.cpu.total), m.pm?.avgFreq.map { Fmt.ghz($0) }].compactMap { $0 }.joined(separator: "  "),
                                       m.temps.cpu.map { Fmt.temp($0) }].compactMap { $0 },
                               values: m.series("cpu"), color: Palette.cpu, selected: $0)
                }
                row(.memory) {
                    SidebarRow(title: "Память",
                               lines: ["\(Fmt.num(Double(m.mem.used) / 1_073_741_824))/\(Fmt.bytes(m.mem.total)) (\(Fmt.pct(Double(m.mem.used) / Double(max(m.mem.total, 1)))))"],
                               values: m.series("mem"), maxValue: Double(m.mem.total), color: Palette.mem, selected: $0)
                }
                ForEach(m.disks.filter { showDiskImages || $0.interconnect != "Virtual Interface" }) { d in
                    row(.disk(d.id)) {
                        SidebarRow(title: "Диск \(d.index) (\(d.volumes.first?.name ?? d.bsd))",
                                   lines: [d.kind, [Fmt.pct(d.active), m.diskTemp(d).map { Fmt.temp($0) }].compactMap { $0 }.joined(separator: "  ")],
                                   values: m.series("disk.\(d.id).active"), color: Palette.disk, selected: $0)
                    }
                }
                ForEach(m.nets) { n in
                    let recv = m.series("net.\(n.id).recv"), send = m.series("net.\(n.id).send")
                    row(.network(n.id)) {
                        SidebarRow(title: n.name, lines: ["Отпр.: \(Fmt.bits(n.sendBits))", "Получ.: \(Fmt.bits(n.recvBits))"],
                                   values: recv, second: send,
                                   maxValue: Fmt.niceCeil(max(recv.max() ?? 0, send.max() ?? 0), minimum: 100_000),
                                   color: Palette.net, selected: $0)
                    }
                }
                if let g = m.gpu {
                    row(.gpu) {
                        SidebarRow(title: "Графический процессор",
                                   lines: [g.name, [Fmt.pct(g.device), m.temps.gpu.map { Fmt.temp($0) }].compactMap { $0 }.joined(separator: "  ")],
                                   values: m.series("gpu"), color: Palette.gpu, selected: $0)
                    }
                }
                if let b = m.battery {
                    let load = m.series("bat.load")
                    row(.battery) {
                        SidebarRow(title: "Аккумулятор",
                                   lines: ["\(b.percent)%  \(b.charging ? "⚡︎" : b.external ? "сеть" : "")",
                                           Fmt.watts(b.systemWatts)],
                                   values: load, maxValue: Fmt.niceCeil(load.max() ?? 0, minimum: 10),
                                   color: Palette.battery, selected: $0)
                    }
                }
            }
            .padding(8)
        }
    }

    private func row<V: View>(_ s: Section, @ViewBuilder _ content: (Bool) -> V) -> some View {
        content(selection == s).onTapGesture { selection = s }
    }
}

// MARK: - Root

struct ContentView: View {
    @EnvironmentObject var m: Monitor
    @State private var selection: Section = .cpu

    var body: some View {
        HStack(spacing: 0) {
            Sidebar(selection: $selection)
                .frame(width: 260)
                .background(.background.secondary)
            Divider()
            Group {
                switch resolved {
                case .cpu: CPUPage()
                case .memory: MemoryPage()
                case .disk(let id): if let d = m.disks.first(where: { $0.id == id }) { DiskPage(d: d) }
                case .network(let id): if let n = m.nets.first(where: { $0.id == id }) { NetworkPage(n: n) }
                case .gpu: if let g = m.gpu { GPUPage(g: g) }
                case .battery: if let b = m.battery { BatteryPage(b: b) }
                }
            }
            .padding(22)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
        .navigationTitle(m.paused ? "Диспетчер — пауза" : "Диспетчер")
    }

    /// Если выбранное устройство исчезло (отключили диск/сеть) — возвращаемся к ЦП.
    private var resolved: Section {
        switch selection {
        case .disk(let id) where !m.disks.contains { $0.id == id }: return .cpu
        case .network(let id) where !m.nets.contains { $0.id == id }: return .cpu
        case .gpu where m.gpu == nil: return .cpu
        case .battery where m.battery == nil: return .cpu
        default: return selection
        }
    }
}

// MARK: - Pages

struct CPUPage: View {
    @EnvironmentObject var m: Monitor
    @AppStorage("cpuPerCore") private var perCore = false

    var body: some View {
        let i = m.info
        VStack(alignment: .leading, spacing: 5) {
            PageHeader(title: "ЦП", detail: i.cpuModel)
            HStack {
                Text("% использования за \(Fmt.window(m.interval))").font(.system(size: 11)).foregroundStyle(.secondary)
                Spacer()
                FreqControl()
                Picker("", selection: $perCore) {
                    Text("Общая загрузка").tag(false)
                    Text("Логические процессоры").tag(true)
                }
                .pickerStyle(.segmented).labelsHidden().fixedSize()
                Text("100%").font(.system(size: 11)).foregroundStyle(.secondary)
            }
            if perCore {
                coreGrid
            } else {
                GraphView(values: m.series("cpu"), second: m.series("cpu.sys"), secondStyle: .filled, color: Palette.cpu)
                    .frame(minHeight: 140, maxHeight: .infinity)
            }
            GraphCaption(left: perCore ? "" : "Светлая заливка — пользователь, тёмная — система (ядро)", right: "0")
            if !perCore && (m.temps.cpu != nil || m.pm != nil) {
                MiniGraphs(items: [
                    m.temps.cpu.map { _ in MiniGraphs.Item(title: "Температура", value: Fmt.temp(m.temps.cpu), series: m.series("temp.cpu"), max: 110) },
                    m.pm.map { _ in
                        let f = m.series("freq.cpu")
                        return MiniGraphs.Item(title: "Частота", value: Fmt.ghz(m.pm?.avgFreq), series: f, max: max(f.max() ?? 0, 1e9) * 1.1)
                    },
                ].compactMap { $0 }, color: Palette.cpu)
            }
            StatsSection(
                big: [
                    [Stat(label: "Использование", value: Fmt.pct(m.cpu.total)),
                     Stat(label: "Скорость", value: Fmt.ghz(m.pm?.avgFreq)),
                     Stat(label: "Температура", value: Fmt.temp(m.temps.cpu))],
                    [Stat(label: "Пользователь", value: Fmt.pct(m.cpu.user)),
                     Stat(label: "Система", value: Fmt.pct(m.cpu.system)),
                     Stat(label: "Мощность", value: Fmt.watts(m.pm?.cpuWatts))],
                    [Stat(label: "Процессы", value: "\(m.cpu.processes)"),
                     Stat(label: "Средняя нагрузка (1/5/15 мин)",
                          value: "\(Fmt.num(m.cpu.load.0, 2))  \(Fmt.num(m.cpu.load.1, 2))  \(Fmt.num(m.cpu.load.2, 2))"),
                     Stat(label: "Время работы", value: Fmt.uptime(since: i.bootTime))],
                ],
                details: [
                    m.temps.cpuMax.map { Stat(label: "Горячая точка:", value: Fmt.temp($0)) },
                    m.temps.pCores.map { Stat(label: "Температура ядер P:", value: Fmt.temp($0)) },
                    m.temps.eCores.map { Stat(label: "Температура ядер E:", value: Fmt.temp($0)) },
                    Stat(label: "Тепловое состояние:", value: Fmt.thermal(m.thermal)),
                ].compactMap { $0} + (m.pm?.clusters ?? []).map {
                    Stat(label: "Кластер \($0.name):", value: Fmt.ghz($0.freq))
                } + [
                    i.pCores.map { Stat(label: "Производительные ядра:", value: "\($0)") },
                    i.eCores.map { Stat(label: "Эффективные ядра:", value: "\($0)") },
                    Stat(label: "Ядра:", value: "\(i.physicalCPUs)"),
                    Stat(label: "Логические процессоры:", value: "\(i.logicalCPUs)"),
                    i.l1d.map { Stat(label: "Кэш L1 (данные, P):", value: Fmt.bytes(Double($0), digits: 0)) },
                    i.l2.map { Stat(label: "Кэш L2 (P-кластер):", value: Fmt.bytes(Double($0), digits: 0)) },
                    Stat(label: "Архитектура:", value: i.arch),
                ].compactMap { $0 }
            )
        }
    }

    private var coreGrid: some View {
        GeometryReader { geo in
            let n = max(m.cpu.perCore.count, 1)
            let spacing: CGFloat = 6
            let cols = n <= 4 ? n : Int(ceil(sqrt(Double(n) * geo.size.width / max(geo.size.height, 1) / 1.6)))
            let rows = Int(ceil(Double(n) / Double(cols)))
            let w = (geo.size.width - spacing * CGFloat(cols - 1)) / CGFloat(cols)
            let h = (geo.size.height - spacing * CGFloat(rows - 1)) / CGFloat(rows)
            VStack(spacing: spacing) {
                ForEach(0..<rows, id: \.self) { r in
                    HStack(spacing: spacing) {
                        ForEach(0..<cols, id: \.self) { c in
                            let idx = r * cols + c
                            if idx < m.cpu.perCore.count {
                                ZStack(alignment: .topLeading) {
                                    GraphView(values: m.series("core\(idx)"), color: Palette.cpu)
                                    Text("ЦП \(idx)\(m.info.coreKind(idx).map { " · \($0)" } ?? "")  \(Fmt.pct(m.cpu.perCore[idx]))\(m.pm?.coreFreq[idx].map { "  " + Fmt.ghz($0) } ?? "")")
                                        .font(.system(size: 10)).foregroundStyle(.secondary).padding(4)
                                }
                                .frame(width: w, height: h)
                            } else {
                                Color.clear.frame(width: w, height: h)
                            }
                        }
                    }
                }
            }
        }
        .frame(minHeight: 160, maxHeight: .infinity)
    }
}

struct MemoryPage: View {
    @EnvironmentObject var m: Monitor

    var body: some View {
        let mem = m.mem
        let total = Double(max(mem.total, 1))
        VStack(alignment: .leading, spacing: 5) {
            PageHeader(title: "Память", detail: Fmt.bytes(mem.total))
            GraphCaption(left: "Использование памяти за \(Fmt.window(m.interval))", right: Fmt.bytes(mem.total))
            GraphView(values: m.series("mem"), maxValue: total, color: Palette.mem)
                .frame(minHeight: 160, maxHeight: .infinity)
            GraphCaption(left: "Структура памяти", right: "")
                .padding(.top, 10)
            CompositionBar(parts: [
                (Double(mem.app), Palette.mem.opacity(0.55), "Приложения"),
                (Double(mem.wired), Palette.mem.opacity(0.85), "Неперемещаемая"),
                (Double(mem.compressed), Palette.mem.opacity(0.35), "Сжатая"),
                (Double(mem.cached), Palette.mem.opacity(0.15), "Кэш файлов"),
                (Double(mem.free), Color.clear, "Свободно"),
            ], total: total)
            .frame(height: 46)
            StatsSection(
                big: [
                    [Stat(label: "Используется (сжатая)", value: "\(Fmt.bytes(mem.used)) (\(Fmt.bytes(mem.compressed)))"),
                     Stat(label: "Доступно", value: Fmt.bytes(mem.available))],
                    [Stat(label: "Кэшировано", value: Fmt.bytes(mem.cached)),
                     Stat(label: "Подкачка", value: "\(Fmt.bytes(mem.swapUsed)) / \(Fmt.bytes(mem.swapTotal))")],
                    [Stat(label: "Нагрузка на память", value: mem.pressure.map { "\($0)%" } ?? "—")],
                ],
                details: [
                    Stat(label: "Приложения:", value: Fmt.bytes(mem.app)),
                    Stat(label: "Неперемещаемая:", value: Fmt.bytes(mem.wired)),
                    Stat(label: "Сжатая:", value: Fmt.bytes(mem.compressed)),
                    Stat(label: "Кэш файлов:", value: Fmt.bytes(mem.cached)),
                    Stat(label: "Свободно:", value: Fmt.bytes(mem.free)),
                    Stat(label: "Размер страницы:", value: Fmt.bytes(Double(m.info.pageSize), digits: 0)),
                ]
            )
        }
    }
}

struct CompositionBar: View {
    let parts: [(Double, Color, String)]
    let total: Double

    var body: some View {
        GeometryReader { geo in
            HStack(spacing: 0) {
                ForEach(parts.indices, id: \.self) { i in
                    let p = parts[i]
                    let w = geo.size.width * CGFloat(max(p.0, 0) / total)
                    Rectangle().fill(p.1)
                        .frame(width: max(w, 0))
                        .overlay(alignment: .trailing) {
                            if i < parts.count - 1 { Rectangle().fill(Palette.mem).frame(width: 1) }
                        }
                        .help("\(p.2): \(Fmt.bytes(p.0))")
                }
            }
            .frame(width: geo.size.width, height: geo.size.height, alignment: .leading)
            .overlay(Rectangle().stroke(Palette.mem, lineWidth: 1))
        }
    }
}

struct DiskPage: View {
    @EnvironmentObject var m: Monitor
    let d: DiskSample

    var body: some View {
        let read = m.series("disk.\(d.id).read"), write = m.series("disk.\(d.id).write")
        let scale = Fmt.niceCeil(max(read.max() ?? 0, write.max() ?? 0), minimum: 1_048_576)
        VStack(alignment: .leading, spacing: 5) {
            PageHeader(title: "Диск \(d.index) (\(d.volumes.first?.name ?? d.bsd))", detail: d.name)
            GraphCaption(left: "Активное время", right: "100%")
            GraphView(values: m.series("disk.\(d.id).active"), color: Palette.disk)
                .frame(minHeight: 70, maxHeight: .infinity)
            GraphCaption(left: Fmt.window(m.interval), right: "0")
            GraphCaption(left: "Скорость передачи данных  (сплошная — чтение, пунктир — запись)", right: Fmt.byteRate(scale))
                .padding(.top, 8)
            GraphView(values: read, second: write, maxValue: scale, color: Palette.disk)
                .frame(minHeight: 70, maxHeight: .infinity)
            GraphCaption(left: "", right: "0")
            if !d.volumes.isEmpty {
                VStack(spacing: 6) {
                    // Имя тома нужно, только если томов на диске несколько.
                    ForEach(d.volumes) { VolumeBar(v: $0, showName: d.volumes.count > 1) }
                }
                .padding(.top, 10)
            }
            StatsSection(
                big: [
                    [Stat(label: "Активное время", value: Fmt.pct(d.active)),
                     Stat(label: "Среднее время отклика", value: "\(Fmt.num(d.responseMs, 2)) мс"),
                     Stat(label: "Температура", value: Fmt.temp(m.diskTemp(d)))],
                    [Stat(label: "Скорость чтения", value: Fmt.byteRate(d.readBps)),
                     Stat(label: "Скорость записи", value: Fmt.byteRate(d.writeBps)),
                     Stat(label: "Занято", value: d.usage.map { "\(Fmt.bytes($0.used)) (\(Fmt.pct(Double($0.used) / Double($0.total))))" } ?? "—")],
                    [Stat(label: "Прочитано всего", value: Fmt.bytes(d.totalRead, digits: 2)),
                     Stat(label: "Записано всего", value: Fmt.bytes(d.totalWrite, digits: 2)),
                     Stat(label: "Свободно", value: d.usage.map { Fmt.bytes($0.total - $0.used) } ?? "—")],
                ],
                details: [
                    Stat(label: "Ёмкость:", value: Fmt.bytes(d.size)),
                    Stat(label: "Тип:", value: d.kind),
                    Stat(label: "Интерфейс:", value: d.interconnect.isEmpty ? "—" : d.interconnect),
                    Stat(label: "Съёмный:", value: d.removable ? "Да" : "Нет"),
                    Stat(label: "BSD-имя:", value: d.bsd),
                    Stat(label: "Счётчики:", value: "с момента включения"),
                ]
            )
        }
    }
}

struct NetworkPage: View {
    @EnvironmentObject var m: Monitor
    let n: NetSample

    var body: some View {
        let recv = m.series("net.\(n.id).recv"), send = m.series("net.\(n.id).send")
        let scale = Fmt.niceCeil(max(recv.max() ?? 0, send.max() ?? 0), minimum: 100_000)
        VStack(alignment: .leading, spacing: 5) {
            PageHeader(title: n.name, detail: n.bsd)
            GraphCaption(left: "Пропускная способность  (сплошная — получение, пунктир — отправка)", right: Fmt.bits(scale))
            GraphView(values: recv, second: send, maxValue: scale, color: Palette.net)
                .frame(minHeight: 200, maxHeight: .infinity)
            GraphCaption(left: Fmt.window(m.interval), right: "0")
            StatsSection(
                big: [
                    [Stat(label: "Отправка", value: Fmt.bits(n.sendBits)),
                     Stat(label: "Отправлено всего", value: Fmt.bytes(n.totalSent, digits: 2)),
                     Stat(label: "Исходящие пакеты", value: "\(Fmt.num(n.packetsOutRate, 0))/с")],
                    [Stat(label: "Получение", value: Fmt.bits(n.recvBits)),
                     Stat(label: "Получено всего", value: Fmt.bytes(n.totalRecv, digits: 2)),
                     Stat(label: "Входящие пакеты", value: "\(Fmt.num(n.packetsInRate, 0))/с")],
                ],
                details: [
                    Stat(label: "Имя адаптера:", value: n.name),
                    Stat(label: "Тип подключения:", value: n.type),
                    Stat(label: "Интерфейс:", value: n.bsd),
                    Stat(label: "IPv4-адрес:", value: n.ipv4.isEmpty ? "—" : n.ipv4.joined(separator: "\n")),
                    Stat(label: "IPv6-адрес:", value: n.ipv6.isEmpty ? "—" : n.ipv6.joined(separator: "\n")),
                    Stat(label: "Пакетов отправлено:", value: Fmt.count(n.packetsOut)),
                    Stat(label: "Пакетов получено:", value: Fmt.count(n.packetsIn)),
                    Stat(label: "Ошибки (вх. / исх.):", value: "\(Fmt.count(n.errorsIn)) / \(Fmt.count(n.errorsOut))"),
                    Stat(label: "Счётчики:", value: "с момента включения"),
                ]
            )
        }
    }
}

struct GPUPage: View {
    @EnvironmentObject var m: Monitor
    let g: GPUSample

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            PageHeader(title: "Графический процессор", detail: g.name)
            GraphCaption(left: "Загрузка устройства", right: "100%")
            GraphView(values: m.series("gpu"), color: Palette.gpu)
                .frame(minHeight: 160, maxHeight: .infinity)
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 4) {
                    GraphCaption(left: "Рендерер", right: Fmt.pct(g.renderer))
                    GraphView(values: m.series("gpu.renderer"), color: Palette.gpu)
                }
                VStack(alignment: .leading, spacing: 4) {
                    GraphCaption(left: "Тайлер", right: Fmt.pct(g.tiler))
                    GraphView(values: m.series("gpu.tiler"), color: Palette.gpu)
                }
            }
            .frame(minHeight: 70, maxHeight: 140)
            .padding(.top, 8)
            StatsSection(
                big: [
                    [Stat(label: "Загрузка", value: Fmt.pct(g.device)),
                     Stat(label: "Рендерер", value: Fmt.pct(g.renderer)),
                     Stat(label: "Тайлер", value: Fmt.pct(g.tiler))],
                    [Stat(label: "Память GPU (используется)", value: Fmt.bytes(g.memInUse)),
                     Stat(label: "Выделено", value: Fmt.bytes(g.memAlloc))],
                    [Stat(label: "Температура", value: Fmt.temp(m.temps.gpu)),
                     Stat(label: "Частота", value: Fmt.ghz(m.pm?.gpuFreq)),
                     Stat(label: "Мощность", value: Fmt.watts(m.pm?.gpuWatts))],
                ],
                details: [
                    m.temps.gpuMax.map { Stat(label: "Горячая точка:", value: Fmt.temp($0)) },
                    g.cores.map { Stat(label: "Ядра GPU:", value: "\($0)") },
                    Stat(label: "Память:", value: "общая с системой"),
                    Stat(label: "Всего ОЗУ:", value: Fmt.bytes(m.info.memTotal)),
                ].compactMap { $0 }
            )
        }
    }
}

// MARK: - Extra widgets

struct MiniGraphs: View {
    struct Item { let title: String; let value: String; let series: [Double]; let max: Double }
    let items: [Item]
    let color: Color

    var body: some View {
        HStack(spacing: 12) {
            ForEach(items.indices, id: \.self) { i in
                VStack(alignment: .leading, spacing: 4) {
                    GraphCaption(left: items[i].title, right: items[i].value)
                    GraphView(values: items[i].series, maxValue: items[i].max, color: color)
                }
            }
        }
        .frame(minHeight: 60, maxHeight: 110)
        .padding(.top, 6)
    }
}

/// Кнопка включения частот (powermetrics требует прав администратора).
struct FreqControl: View {
    @EnvironmentObject var m: Monitor

    var body: some View {
        switch m.freqState {
        case .off:
            Button("Показать частоты…") { m.startFrequencies() }
                .help(PowerMetricsRunner.ruleInstalled ? "Частоты читаются системной утилитой powermetrics"
                       : "Пароль администратора понадобится один раз: частоты читаются системной утилитой powermetrics")
        case .starting:
            HStack(spacing: 6) {
                ProgressView().controlSize(.small)
                Text(PowerMetricsRunner.ruleInstalled ? "Запуск…" : "Ожидание пароля…").font(.system(size: 11)).foregroundStyle(.secondary)
            }
        case .running:
            EmptyView()
        case .failed(let msg):
            HStack(spacing: 6) {
                Text(msg).font(.system(size: 11)).foregroundStyle(.secondary)
                Button("Повторить") { m.startFrequencies() }
            }
        }
    }
}

// MARK: - Disk volumes

struct VolumeBar: View {
    let v: VolumeInfo
    var showName = true

    var body: some View {
        let frac = v.total > 0 ? Double(v.used) / Double(v.total) : 0
        HStack(spacing: 10) {
            if showName {
                Text(v.name).font(.system(size: 12, weight: .medium)).lineLimit(1).frame(width: 130, alignment: .leading)
            }
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Rectangle().fill(Palette.disk.opacity(0.08))
                    Rectangle().fill(frac > 0.9 ? Color.red.opacity(0.75) : Palette.disk.opacity(0.7))
                        .frame(width: geo.size.width * frac)
                }
                .overlay(Rectangle().stroke(Palette.disk, lineWidth: 1))
            }
            .frame(height: 16)
            Text("\(Fmt.bytes(v.used)) из \(Fmt.bytes(v.total)) · свободно \(Fmt.bytes(v.available))")
                .font(.system(size: 11)).foregroundStyle(.secondary).monospacedDigit()
                .frame(width: 260, alignment: .leading)
        }
        .help(v.mount)
    }
}

// MARK: - Battery

struct BatteryHistoryView: View {
    let points: [BatteryPoint]
    var hours: Double = 12
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        Canvas { ctx, size in
            let rect = CGRect(origin: .zero, size: size)
            ctx.fill(Path(rect), with: .color(scheme == .dark ? Color.black.opacity(0.25) : .white))
            let now = Date(), start = now.addingTimeInterval(-hours * 3600)
            func x(_ d: Date) -> CGFloat { CGFloat(max(0, d.timeIntervalSince(start)) / (hours * 3600)) * size.width }
            func y(_ p: Int) -> CGFloat { size.height - CGFloat(p) / 100 * size.height }

            // Точки до начала окна задают состояние на его левом краю.
            let before = points.last { $0.date <= start }
            var pts = points.filter { $0.date > start }
            if let before { pts.insert(BatteryPoint(date: start, percent: before.percent, onAC: before.onAC), at: 0) }
            guard !pts.isEmpty else { return }

            // Зелёные полосы — работа от сети.
            for (i, p) in pts.enumerated() where p.onAC {
                let end = i + 1 < pts.count ? pts[i + 1].date : now
                ctx.fill(Path(CGRect(x: x(p.date), y: 0, width: max(x(end) - x(p.date), 1), height: size.height)),
                         with: .color(Palette.battery.opacity(0.22)))
            }
            var grid = Path()
            for i in 1..<4 { let gy = size.height * CGFloat(i) / 4; grid.move(to: .init(x: 0, y: gy)); grid.addLine(to: .init(x: size.width, y: gy)) }
            for i in 1..<12 { let gx = size.width * CGFloat(i) / 12; grid.move(to: .init(x: gx, y: 0)); grid.addLine(to: .init(x: gx, y: size.height)) }
            ctx.stroke(grid, with: .color(Palette.battery.opacity(0.12)), lineWidth: 0.5)

            var line = Path()
            line.move(to: .init(x: x(pts[0].date), y: y(pts[0].percent)))
            for p in pts.dropFirst() { line.addLine(to: .init(x: x(p.date), y: y(p.percent))) }
            line.addLine(to: .init(x: size.width, y: y(pts.last!.percent)))
            ctx.stroke(line, with: .color(Color(red: 0.2, green: 0.6, blue: 0.85)), lineWidth: 1.5)
            ctx.stroke(Path(rect.insetBy(dx: 0.5, dy: 0.5)), with: .color(Palette.battery), lineWidth: 1)
        }
    }
}

struct BatteryPage: View {
    @EnvironmentObject var m: Monitor
    let b: BatterySample

    var body: some View {
        let load = m.series("bat.load")
        let scale = Fmt.niceCeil(load.max() ?? 0, minimum: 10)
        let since = m.powerSince.map { Fmt.duration(Date().timeIntervalSince($0)) } ?? "—"
        VStack(alignment: .leading, spacing: 5) {
            PageHeader(title: "Аккумулятор", detail: "\(b.percent)% · \(b.status)")
            GraphCaption(left: "Энергопотребление системы за \(Fmt.window(m.interval))", right: "\(Fmt.num(scale, 0)) Вт")
            GraphView(values: load, maxValue: scale, color: Palette.battery)
                .frame(minHeight: 90, maxHeight: .infinity)
            GraphCaption(left: "Заряд (последние 12 ч) — зелёным отмечена работа от сети", right: "100%")
                .padding(.top, 8)
            BatteryHistoryView(points: m.batHistory)
                .frame(minHeight: 90, maxHeight: .infinity)
            GraphCaption(left: "12 ч назад", right: "сейчас")
            StatsSection(
                big: [
                    [Stat(label: "Оставшийся заряд", value: "\(b.percent)%"),
                     Stat(label: "Состояние", value: b.status),
                     Stat(label: b.external ? "От сети переменного тока" : "От аккумулятора", value: since)],
                    [Stat(label: "Потребление системы", value: Fmt.watts(b.systemWatts)),
                     Stat(label: b.amperage >= 0 ? "Мощность заряда" : "Мощность разряда", value: Fmt.watts(abs(b.batteryWatts))),
                     Stat(label: b.charging ? "До полной зарядки" : "Осталось работы",
                          value: (b.charging ? b.minutesToFull : b.minutesToEmpty).map { Fmt.duration(Double($0) * 60) } ?? "—")],
                ],
                details: [
                    b.health.map { Stat(label: "Максимальная ёмкость:", value: Fmt.pct($0)) },
                    Stat(label: "Циклы перезарядки:", value: b.designCycles.map { "\(b.cycles) из \($0)" } ?? "\(b.cycles)"),
                    Stat(label: "Ёмкость сейчас:", value: "\(b.rawCurrent) / \(b.rawMax) мА·ч"),
                    Stat(label: "Проектная ёмкость:", value: "\(b.design) мА·ч"),
                    Stat(label: "Напряжение:", value: "\(Fmt.num(b.voltage, 2)) В"),
                    Stat(label: "Ток:", value: "\(Int(b.amperage)) мА"),
                    Stat(label: "Температура:", value: Fmt.temp(b.temperature ?? m.temps.battery)),
                    b.adapterWatts.map { w in Stat(label: "Адаптер питания:", value: "\(w) Вт" + (b.adapterVolts.map { ", \(Fmt.num($0, 0)) В" } ?? "")) },
                ].compactMap { $0 }
            )
        }
    }
}
