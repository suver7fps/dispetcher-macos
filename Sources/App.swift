import SwiftUI
import AppKit

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
}

@main
struct PerfMonitorApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @StateObject private var monitor = Monitor()
    @AppStorage("showDiskImages") private var showDiskImages = false

    var body: some Scene {
        WindowGroup("Диспетчер") {
            ContentView()
                .environmentObject(monitor)
                .frame(minWidth: 940, minHeight: 640)
        }
        .defaultSize(width: 1120, height: 760)
        .commands {
            CommandMenu("Вид") {
                Picker("Скорость обновления", selection: $monitor.interval) {
                    Text("Высокая (0,5 с)").tag(0.5)
                    Text("Обычная (1 с)").tag(1.0)
                    Text("Низкая (4 с)").tag(4.0)
                }
                Toggle("Показывать образы дисков", isOn: $showDiskImages)
                if monitor.freqState == .running || monitor.freqState == .starting {
                    Button("Скрыть частоты") { monitor.stopFrequencies() }
                } else {
                    Button(PowerMetricsRunner.ruleInstalled ? "Показать частоты"
                                                            : "Показать частоты (пароль один раз)…") { monitor.startFrequencies() }
                }
                if PowerMetricsRunner.ruleInstalled {
                    Button("Удалить разрешение на частоты…") { monitor.revokeFrequencyPermission() }
                }
                Divider()
                Toggle("Пауза", isOn: $monitor.paused)
                    .keyboardShortcut("p", modifiers: [.command])
            }
        }
    }
}
