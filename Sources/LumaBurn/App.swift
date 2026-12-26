import SwiftUI
import AppKit
import DiscRecording

struct JobSheet: View {
    @Bindable var studio: Studio
    let panel: Panel
    @State private var ask = false
    private func readout(_ title: String, value: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Text(title).foregroundStyle(muted).fixedSize()
            Spacer(minLength: 0)
            Text(value).monospacedDigit().multilineTextAlignment(.trailing).foregroundStyle(ink)
        }
    }

    var body: some View {
        VStack(spacing: 21) {
            if panel != .review && panel != .history {
                Image(systemName: panel == .report ? (studio.reportOK ? "checkmark.circle.fill" : "exclamationmark.circle.fill") : "opticaldisc")
                    .font(.system(size: 44)).foregroundStyle(panel == .report && !studio.reportOK ? .orange : accent)
            }
            switch panel {
            case .history:
                HistoryView(studio: studio)
            case .review:
                InspectionView(studio: studio)
            case .progress:
                Text(studio.phase).font(.title2.bold())
                LevelStrip(fraction: studio.progress).padding(9).background(DisplayGlass()).bezel(6)
                if studio.demoRunning {
                    Text("模拟写速  " + studio.requestedRate + " · 加速演示").foregroundStyle(muted)
                } else if !studio.verifying {
                    readout(ui("请求写速","Requested speed","要求速度"), value: studio.requestedRate)
                    readout(ui("实时写速","Current speed","現在の速度"), value: studio.liveRate.map(CDRate.label) ?? "暂无数据").monospacedDigit()
                }
                if let time = studio.clock.estimate { readout("预计剩余", value: "约 " + time + " · 不含验盘") }
                if let alert = studio.powerAlert { Text(alert).foregroundStyle(warning) }
                if let alert = studio.clock.warning { Text(alert).foregroundStyle(warning) }
                Text((studio.demoRunning ? "模拟模式 · " : "") + "\(Int(studio.progress * 100))%").monospacedDigit()
                Button(studio.demoRunning ? ui("取消模拟","Cancel demo","デモ中止") : studio.verifying ? ui("停止验证","Stop verification","検証停止") : ui("中止刻录","Abort burn","書き込み中止")) {
                    if studio.demoRunning || studio.verifying { studio.cancel() } else { ask = true }
                }.disabled(studio.abortRequested)
            case .report:
                Text(studio.result).font(.title2.bold())
                Text(studio.record?.rate ?? studio.rateSummary).foregroundStyle(muted).monospacedDigit().multilineTextAlignment(.center)
                if let job = studio.record, let table = job.tableStatus, let audio = job.audioStatus {
                    VStack(spacing: 8) {
                        if job.sealed { readout("写入与封盘", value: "已完成") }
                        readout("曲目表", value: table)
                        readout("音频比对", value: audio)
                    }
                }
                ScrollView {
                    Text(studio.details).multilineTextAlignment(.center).lineSpacing(5).foregroundStyle(muted).textSelection(.enabled)
                        .frame(maxWidth: .infinity).padding(15)
                }.frame(height: 118).background(DisplayGlass()).bezel()
                if let message = studio.historyWarning { Text(message).foregroundStyle(warning) }
                HStack {
                    Button(ui("导出报告","Report","レポート")) { studio.export() }.buttonStyle(ActionStyle())
                    Spacer()
                    if studio.record?.sealed == true || studio.record?.kind == .check {
                        Button(ui("重新验盘…","Verify again…","再検証…")) { studio.showHistory(recheck: true) }.buttonStyle(ActionStyle())
                    } else {
                        Button(ui("查看记录","History","履歴")) { studio.showHistory(recheck: true) }.buttonStyle(ActionStyle())
                    }
                    if studio.hasNext && studio.reportOK && (studio.demoRunning || studio.record?.kind == .burn) {
                        Button(ui("下一张","Next disc","次のディスク")) {
                            studio.discIndex += 1
                            studio.panel = nil
                            studio.refresh()
                            if !studio.simulated { studio.notice = "请换入下一张空白 CD-R，再检查并确认。" }
                        }.buttonStyle(ActionStyle())
                    }
                    Button(ui("完成","Done","完了")) { studio.panel = nil; studio.refresh() }.buttonStyle(ActionStyle(primary: true)).keyboardShortcut(.defaultAction)
                }
            }
        }.frame(width: panel == .history ? 632 : panel == .review ? 460 : 390).padding(30).foregroundStyle(ink).background(Titanium()).preferredColorScheme(.dark).interactiveDismissDisabled()
            .alert(ui("中止后这张 CD-R 可能无法再用","Stopping may make this CD-R unusable.","中止すると CD-R が使用できなくなる可能性があります。"), isPresented: $ask) {
                Button(ui("继续刻录","Continue burn","書き込み続行"),role: .cancel) {}
                Button(ui("中止刻录","Abort burn","書き込み中止"),role: .destructive) { studio.cancel() }
            }
    }
}

@MainActor final class AppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate {
    let bench = Workbench()
    let studio = Studio(draft: .local, preferences: .standard, historyStore: .local)
    func applicationDidFinishLaunching(_ notification: Notification) {
        bench.open(.data)
        let center = DRNotificationCenter.currentRunLoop()
        center?.addObserver(self, selector: #selector(deviceChanged(_:)), name: Notification.Name.DRDeviceStatusChanged.rawValue, object: nil)
        center?.addObserver(self, selector: #selector(deviceChanged(_:)), name: Notification.Name.DRDeviceDisappeared.rawValue, object: nil)
        NSApp.setActivationPolicy(.regular)
        NSApp.activate(ignoringOtherApps: true)
        NSApp.windows.first { $0.canBecomeMain }?.delegate = self
    }
    @objc private func deviceChanged(_ note: Notification) {
        guard let device = note.object as? DRDevice, let id = device.ioRegistryEntryPath() else { return }
        let state = note.userInfo?[DRDeviceMediaStateKey] as? String
        if note.name == Notification.Name.DRDeviceDisappeared ||
            state == DRDeviceMediaStateInTransition || state == DRDeviceMediaStateNone {
            studio.mediaChanged(id)
            bench.mediaChanged(id)
        }
    }
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        (studio.running || bench.busy) ? .terminateCancel : .terminateNow
    }
    func windowShouldClose(_ sender: NSWindow) -> Bool { !studio.running && !bench.busy }
    func applicationWillTerminate(_ notification: Notification) {
        DRNotificationCenter.currentRunLoop()?.removeObserver(self, name: nil, object: nil)
        bench.invalidate()
        studio.cleanup()
    }
}

@main struct LumaBurnApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) var delegate
    var body: some Scene {
        Window("LumaBurn", id: "main") {
            Home(studio: delegate.studio, bench: delegate.bench)
        }.defaultSize(width: 1080, height: 738).windowStyle(.hiddenTitleBar)
            .windowResizability(.contentMinSize)
    }
}
