import Foundation
import DiscRecording

// DiscRecording uses decimal kB/s, including fractional rates. Keep the
// original value all the way to DRBurn, rounding only for display.
enum CDRate {
    static let one = Double(DRDeviceBurnSpeedCD1x)
    static let demo = [4, 8, 12, 16, 24].map { Double($0) * one }

    static func valid(_ rate: Double) -> Bool {
        rate.isFinite && rate > 0 && rate < Double(DRDeviceBurnSpeedMax)
    }

    static func choices(_ values: [NSNumber]) -> [Double] {
        Set(values.map(\.doubleValue).filter(valid)).sorted()
    }

    static func supportedRates(in status: [AnyHashable: Any]) -> [Double] {
        // DiscRecording can put the drive/media combination's rates inside
        // media info. An explicit empty list there overrides generic rates.
        let media = status[DRDeviceMediaInfoKey] as? [String: Any]
        let rates = media?[DRDeviceBurnSpeedsKey] ?? status[DRDeviceBurnSpeedsKey]
        return choices(rates as? [NSNumber] ?? [])
    }

    static func label(_ rate: Double) -> String {
        guard valid(rate) else { return "自动" }
        let factor = rate / one
        let x = abs(factor.rounded() - factor) < 0.05
            ? String(format: "%.0f", factor) : String(format: "%.1f", factor)
        return x + "× · " + String(format: "%.0f kB/s", rate)
    }

    static func estimate(blocks: Int, rate: Double) -> String? {
        guard blocks > 0, valid(rate) else { return nil }
        let seconds = Double(blocks) / 75 * one / rate
        return timecode(seconds, roundUp: true)
    }

    static func current(_ status: [AnyHashable:Any]) -> Double? {
        guard status[DRStatusStateKey] as? String == DRStatusStateTrackWrite else { return nil }
        let progress = status[DRStatusProgressInfoKey] as? [String:Any]
        if let rate = (progress?[DRStatusProgressCurrentKPS] as? NSNumber)?.doubleValue, valid(rate) { return rate }
        if let x = (progress?[DRStatusProgressCurrentXFactor] as? NSNumber)?.doubleValue, valid(x * one) { return x * one }
        if let rate = (status[DRStatusCurrentSpeedKey] as? NSNumber)?.doubleValue, valid(rate) { return rate }
        return nil
    }
}

struct DiscSpace: Equatable {
    let kind: String
    let totalBlocks: Int?
    let isCD: Bool
    let blank: Bool
    var dataBytes: Int64? { totalBlocks.map { Int64($0) * 2048 } }
    var audioBytes: Int64? { isCD ? totalBlocks.map { Int64($0) * 2352 } : nil }

    init(media: [String:Any], free: Int, blank: Bool) {
        self.blank = blank
        let type = media[DRDeviceMediaTypeKey] as? String
        let family = media[DRDeviceMediaClassKey] as? String
        isCD = family == DRDeviceMediaClassCD || type == DRDeviceMediaTypeCDR || type == DRDeviceMediaTypeCDRW
        if type == DRDeviceMediaTypeCDR { kind = "CD-R" }
        else if type == DRDeviceMediaTypeCDRW { kind = "CD-RW" }
        else if isCD { kind = "CD" }
        else if family == DRDeviceMediaClassDVD { kind = "DVD" }
        else if family == DRDeviceMediaClassBD { kind = "BD" }
        else { kind = "光盘" }

        let erasable = (media[DRDeviceMediaBlocksOverwritableKey] as? NSNumber)?.intValue ?? 0
        let used = (media[DRDeviceMediaBlocksUsedKey] as? NSNumber)?.intValue ?? 0
        // A closed disc may expose only its recorded length, not its full capacity.
        if blank && free > 0 { totalBlocks = free }
        else if erasable > 0 { totalBlocks = erasable }
        else if free > 0 && used > 0 { totalBlocks = used + free }
        else { totalBlocks = nil }
    }
}

struct Drive: Identifiable, Equatable {
    let id: String
    let name: String
    let mediaID: UInt64?
    let capacity: Int
    let disc: DiscSpace?
    let speeds: [Double]
    let maximum: Double?
    let problem: String?
    let underrun: Bool
    let cdText: Bool

    static func devices() -> [DRDevice] { DRDevice.devices() as? [DRDevice] ?? [] }

    init(_ device: DRDevice) {
        id = device.ioRegistryEntryPath() ?? ""
        name = device.displayName() ?? "光盘驱动器"
        let caps = device.info()?[DRDeviceWriteCapabilitiesKey] as? [String: Any] ?? [:]
        let status = device.status() ?? [:]
        let media = status[DRDeviceMediaInfoKey] as? [String:Any] ?? [:]
        mediaID = Safety.mediaID(media[DRDeviceMediaBSDNameKey] as? String)
        let free = (media[DRDeviceMediaBlocksFreeKey] as? NSNumber)?.intValue ?? 0
        capacity = free > 0 ? free : Int(device.mediaSpaceFree()?.sectors() ?? 0)
        disc = device.mediaIsPresent() && !device.mediaIsTransitioning()
            ? DiscSpace(media: media, free: capacity, blank: device.mediaIsBlank()) : nil
        let cd = device.mediaType() == DRDeviceMediaTypeCDR
        let limit = (status[DRDeviceMaximumWriteSpeedKey] as? NSNumber)?.doubleValue
        maximum = cd ? limit.flatMap { CDRate.valid($0) ? $0 : nil } : nil
        speeds = cd && device.mediaIsBlank() ? CDRate.supportedRates(in: status) : []
        cdText = caps[DRDeviceCanWriteCDTextKey] as? Bool == true
        underrun = caps[DRDeviceCanUnderrunProtectCDKey] as? Bool == true
        if caps[DRDeviceCanWriteCDRKey] as? Bool != true { problem = "此设备不支持写入 CD-R" }
        else if caps[DRDeviceCanWriteCDSAOKey] as? Bool != true { problem = "此设备不支持 CD 整区写入" }
        else if device.mediaIsTransitioning() { problem = "正在识别盘片…" }
        else if !device.mediaIsPresent() { problem = "请放入空白 CD-R" }
        else if device.mediaType() != DRDeviceMediaTypeCDR { problem = "音乐 CD 模式仅支持 CD-R" }
        else if !device.mediaIsBlank() { problem = "光盘已有内容，请换空白 CD-R" }
        else if capacity <= 0 { problem = "无法确认盘片容量" }
        else if device.mediaIsBusy() { problem = "设备正忙，请关闭其他刻录软件" }
        else { problem = nil }
    }

}

enum Disc {
    static func layout(_ plan: Plan) throws -> [DRTrack] {
        if let issue = plan.issue { throw Problem(issue) }
        return try plan.songs.enumerated().map { index, song in
            guard let track = DRTrack(forAudioFile: song.wav.path),
                  let length = track.properties()?[DRTrackLengthKey] as? NSNumber,
                  length.intValue == song.blocks else { throw Problem("无法生成音轨：\(song.name)，请重新导入") }
            var properties = track.properties() ?? [:]
            properties[DRPreGapLengthKey] = index == 0 ? 150 : plan.pause(before: index) * 75
            properties[DRPreGapIsRequiredKey] = true
            track.setProperties(properties)
            return track
        }
    }

    static func compareTOC(_ plan: Plan, starts: [Int], modes: [Int], end: Int) -> String {
        var position = 0
        let expected = plan.songs.indices.map { i in
            position += plan.pause(before: i) * 75
            defer { position += plan.songs[i].blocks }
            return position
        }
        return match(starts, modes: modes, end: end, expected: expected, blocks: plan.blocks).text
    }

    struct TOC {
        let matches: Bool
        let text: String
    }
    static func match(_ starts: [Int], modes: [Int], end: Int, expected: [Int], blocks: Int) -> TOC {
        guard starts.count == expected.count, modes.count == starts.count, !starts.isEmpty else {
            return TOC(matches: false, text: "曲目表不符 · 曲数不一致")
        }
        for i in starts.indices where modes[i] != 0 || starts[i] != expected[i] {
            return TOC(matches: false, text: "曲目表不符 · 第 \(i+1) 轨")
        }
        guard end == blocks else { return TOC(matches: false, text: "曲目表不符 · 末轨长度异常") }
        return TOC(matches: true, text: "曲目表通过 · \(starts.count) 轨")
    }

    static func toc(_ device: DRDevice, reference: DiscReference) -> TOC? {
        guard let status = device.status(), !device.mediaIsBlank(), device.mediaIsPresent(),
              !device.mediaIsTransitioning() else { return nil }
        let media = status[DRDeviceMediaInfoKey] as? [String: Any] ?? [:]
        guard let tracks = (status[DRDeviceTrackRefsKey] ?? media[DRDeviceTrackRefsKey]) as? [DRTrack],
              !tracks.isEmpty else { return nil }
        let info = (status[DRDeviceTrackInfoKey] ?? media[DRDeviceTrackInfoKey]) as? NSDictionary
        var starts = [Int](), modes = [Int](), end = 0
        for track in tracks {
            let props = track.properties() ?? [:]
            let details = info?[track] as? [String:Any]
            guard let start = (details?[DRTrackStartAddressKey] ?? props[DRTrackStartAddressKey]) as? NSNumber,
                  let length = (details?[DRTrackLengthKey] ?? props[DRTrackLengthKey]) as? NSNumber,
                  let mode = (details?[DRTrackModeKey] ?? props[DRTrackModeKey]) as? NSNumber else { return nil }
            starts.append(start.intValue)
            modes.append(mode.intValue)
            end = start.intValue + length.intValue
        }
        return match(starts, modes: modes, end: end, expected: reference.starts, blocks: reference.blocks)
    }
}

// The BSD registry entry belongs to the mounted media service. It can vanish
// when DiscRecording takes exclusive access. Recheck the entire Drive immediately
// BEFORE acquiring the lock, then check the physical media while holding it.
struct LockedMedia {
    let valid: Bool
    let present: Bool
    let transitioning: Bool
    let blank: Bool
    let cdR: Bool
    let capacity: Int
    let mediaID: UInt64?
    let speeds: [Double]?

    static func read(_ device: DRDevice) -> Self {
        let status = device.status() ?? [:]
        let media = status[DRDeviceMediaInfoKey] as? [String: Any] ?? [:]
        let free = (media[DRDeviceMediaBlocksFreeKey] as? NSNumber)?.intValue ?? 0
        let hasRates = media[DRDeviceBurnSpeedsKey] != nil || status[DRDeviceBurnSpeedsKey] != nil
        return Self(valid: device.isValid(), present: device.mediaIsPresent(),
                    transitioning: device.mediaIsTransitioning(), blank: device.mediaIsBlank(),
                    cdR: device.mediaType() == DRDeviceMediaTypeCDR,
                    capacity: free > 0 ? free : Int(device.mediaSpaceFree()?.sectors() ?? 0),
                    mediaID: Safety.mediaID(media[DRDeviceMediaBSDNameKey] as? String),
                    speeds: hasRates ? CDRate.supportedRates(in: status) : nil)
    }

    func validate(expectedID: UInt64?, expectedCapacity: Int, confirmedRates: [Double], speed: Double) throws {
        guard valid else { throw Problem("光驱已断开，请重新连接并体检。") }
        guard !transitioning else { throw Problem("光驱正在重新识别盘片。请在系统空白 CD 提示中点「忽略」，等识别完成后再体检。") }
        guard present else { throw Problem("独占光驱后未检测到盘片。请在系统弹窗中点「忽略」，等光驱识别后再体检。") }
        guard cdR else { throw Problem("独占光驱后未确认 CD-R 类型。请核对盘片类型，再刷新光驱。") }
        guard blank else { throw Problem("光驱未确认这张 CD-R 为空白盘。请刷新盘片状态，已有内容的盘片不能追加。") }
        guard expectedCapacity > 0, capacity == expectedCapacity else {
            throw Problem("可写容量发生变化（\(expectedCapacity) → \(capacity) 扇区）。请等盘片识别完成，刷新后重新体检。")
        }
        if let expectedID, let mediaID, expectedID != mediaID {
            throw Problem("光驱报告的盘片标识已变化。请核对当前 CD-R 后重新体检。")
        }
        // Missing capability list is distinct from a reported list excluding
        // the selected speed. Never silently substitute another requested speed.
        if speed != 0 && (!confirmedRates.contains(speed) || speeds?.contains(speed) == false) {
            throw Problem("当前盘片不再支持所选写速（\(CDRate.label(speed))）。请刷新写速，选择「自动」或列表中的可用速度。")
        }
    }
}

final class RecorderAccess {
    let device: DRDevice
    private var held = false

    init(target: Drive, speed: Double) throws {
        guard let device = Drive.devices().first(where: { $0.ioRegistryEntryPath() == target.id }),
              device.isValid() else { throw Problem("光驱已断开，请重新连接后再体检。") }
        self.device = device
        let current = Drive(device)
        if let problem = current.problem { throw Problem(problem) }
        guard target.problem == nil, current == target,
              speed == 0 || current.speeds.contains(speed) else {
            throw Problem("独占前光驱、盘片或写速已变化，请刷新并重新体检。")
        }
        guard device.acquireExclusiveAccess() else {
            throw Problem("光驱正被占用。请在 macOS 空白 CD 弹窗中点「忽略」，关闭使用光驱的其他应用，再测试光驱。")
        }
        held = true
        do {
            try LockedMedia.read(device).validate(expectedID: current.mediaID, expectedCapacity: current.capacity,
                                                  confirmedRates: current.speeds, speed: speed)
        } catch {
            release()
            throw error
        }
    }

    func release() {
        guard held else { return }
        held = false
        device.releaseExclusiveAccess()
    }
    deinit { release() }
}

// A session owns the exclusive lock only until the framework reports a terminal state.
final class WriteSession {
    let device: DRDevice
    let burn: DRBurn
    let plan: Plan
    private let access: RecorderAccess
    private var activity: NSObjectProtocol?
    private var layout: [DRTrack]

    init(target: Drive, plan: Plan, speed: Double, layout: [DRTrack], album: Album) throws {
        let text = try album.block(plan.songs.map(\.info))
        if text != nil && !target.cdText { throw Problem("所选设备未报告 CD-Text 写入能力") }
        guard plan.issue == nil, plan.capacity == target.capacity else {
            throw Problem("盘片容量与体检时不符，请重新体检。")
        }
        let access = try RecorderAccess(target: target, speed: speed)
        guard let burn = DRBurn(device: access.device) else {
            access.release()
            throw Problem("无法建立刻录任务，请重新连接光驱。")
        }
        self.access = access
        self.device = access.device
        self.burn = burn
        self.plan = plan
        self.layout = layout
        activity = ProcessInfo.processInfo.beginActivity(options: [.userInitiated, .idleSystemSleepDisabled], reason: "正在刻录音乐 CD")
        var properties: [AnyHashable: Any] = [
            DRBurnStrategyKey: DRBurnStrategyCDSAO, DRBurnStrategyIsRequiredKey: true,
            DRBurnAppendableKey: false, DRBurnOverwriteDiscKey: false,
            DRBurnCompletionActionKey: DRBurnCompletionActionMount, DRBurnVerifyDiscKey: false,
            DRBurnUnderrunProtectionKey: target.underrun
        ]
        if speed != 0 { properties[DRBurnRequestedSpeedKey] = speed }
        if let text { properties[DRCDTextKey] = text }
        burn.setProperties(properties)
        burn.writeLayout(layout)
    }

    func release() {
        access.release()
        if let activity { ProcessInfo.processInfo.endActivity(activity); self.activity = nil }
    }
    deinit { release() }
}

// Verification deliberately has no handle to a burn session or a write operation.
struct VerificationSource {
    struct Medium: Equatable {
        let id: UInt64?
        let node: String?
    }
    let table: @MainActor (DiscReference) throws -> Disc.TOC?
    let medium: @MainActor () throws -> Medium
    let compare: @Sendable (String, Plan, VerifyMode, @escaping @Sendable (Double) -> Void) throws -> Readback.Outcome

    @MainActor static func optical(_ device: DRDevice) -> Self {
        Self(table: { reference in
            guard device.isValid() else { throw Problem("光驱已断开，请重新连接。") }
            return Disc.toc(device, reference: reference)
        }, medium: {
            guard device.isValid() else { throw Problem("光驱已断开，请重新连接。") }
            let drive = Drive(device)
            guard drive.disc?.isCD == true, drive.disc?.blank == false else { throw Problem("请重新放入音乐 CD。") }
            let media = device.status()?[DRDeviceMediaInfoKey] as? [String:Any]
            return Medium(id: drive.mediaID, node: media?[DRDeviceMediaBSDNameKey] as? String ?? device.bsdName())
        }, compare: { try Readback.deviceReader($0, plan: $1, mode: $2, update: $3) })
    }
}
