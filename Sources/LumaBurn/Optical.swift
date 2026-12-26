import Foundation
import DiscRecording

struct OpticalTarget: Identifiable, Equatable {
    let id, name, firmware, type: String
    let mediaID: UInt64?
    let blank, writable, erasable, busy: Bool
    let free: Int
    let rates: [Double]
    var label: String { Self.profiles[type]?.0 ?? type }
    var isDVD: Bool { label.hasPrefix("DVD") }
    var isCD: Bool { label.hasPrefix("CD") }

    static let profiles: [String:(String,String)] = [
        DRDeviceMediaTypeCDR: ("CD-R",DRDeviceCanWriteCDRKey),
        DRDeviceMediaTypeCDRW: ("CD-RW",DRDeviceCanWriteCDRWKey),
        DRDeviceMediaTypeDVDR: ("DVD-R",DRDeviceCanWriteDVDRKey),
        DRDeviceMediaTypeDVDRDualLayer: ("DVD-R DL",DRDeviceCanWriteDVDRDualLayerKey),
        DRDeviceMediaTypeDVDRW: ("DVD-RW",DRDeviceCanWriteDVDRWKey),
        DRDeviceMediaTypeDVDPlusR: ("DVD+R",DRDeviceCanWriteDVDPlusRKey),
        DRDeviceMediaTypeDVDPlusRDoubleLayer: ("DVD+R DL",DRDeviceCanWriteDVDPlusRDoubleLayerKey),
        DRDeviceMediaTypeDVDPlusRW: ("DVD+RW",DRDeviceCanWriteDVDPlusRWKey),
        DRDeviceMediaTypeBDR: ("BD-R",DRDeviceCanWriteBDRKey),
        DRDeviceMediaTypeBDRE: ("BD-RE",DRDeviceCanWriteBDREKey)
    ]

    static func read(_ d: DRDevice) -> Self? {
        guard d.isValid(), let id = d.ioRegistryEntryPath(), !id.isEmpty else { return nil }
        let info = d.info() ?? [:], status = d.status() ?? [:]
        let media = status[DRDeviceMediaInfoKey] as? [String:Any] ?? [:]
        let caps = info[DRDeviceWriteCapabilitiesKey] as? [String:Any] ?? [:]
        let type = d.mediaType() ?? ""
        let free = (media[DRDeviceMediaBlocksFreeKey] as? NSNumber)?.intValue ?? 0
        let present = d.mediaIsPresent() && !d.mediaIsTransitioning()
        return Self(id: id, name: d.displayName() ?? id, firmware: info[DRDeviceFirmwareRevisionKey] as? String ?? "",
                    type: present ? type : "", mediaID: Safety.mediaID(media[DRDeviceMediaBSDNameKey] as? String),
                    blank: present && d.mediaIsBlank(),
                    writable: present && profiles[type].map { caps[$0.1] as? Bool == true } == true,
                    erasable: present && d.mediaIsErasable(), busy: d.mediaIsBusy(),
                    free: free > 0 ? free : Int(d.mediaSpaceFree()?.sectors() ?? 0),
                    rates: CDRate.supportedRates(in: status))
    }

    func issue(kind: ProjectKind, blocks: Int, rate: Double) -> String? {
        if busy { return "光驱正忙，请关闭其他刻录程序。" }
        if type.isEmpty { return "请插入光盘，等待识别完成。" }
        if !writable { return "该光驱未报告此盘型的写入能力。" }
        if kind == .erase {
            guard [DRDeviceMediaTypeCDRW,DRDeviceMediaTypeDVDRW,DRDeviceMediaTypeDVDPlusRW,DRDeviceMediaTypeBDRE].contains(type),
                  erasable, !blank, mediaID != nil else { return "只允许擦除可确认身份、有内容且设备报告可擦除的可重写盘。" }
            return nil
        }
        if kind == .video && !isDVD { return "DVD-Video 请使用空白 DVD。" }
        if !blank { return "仅可写入空白盘，不会覆盖原盘。" }
        if blocks <= 0 { return "请先准备镜像。" }
        if free < blocks { return "可写容量不足或未知，请换盘。" }
        if rate != 0 && !rates.contains(rate) { return "写速已变化，请重新选择。" }
        return nil
    }
}

// Read an immutable staging image at explicit sector offsets, including during verification.
final class ImageProducer: NSObject {
    let file: FileHandle
    let bytes: Int64
    init(_ image: PreparedImage) throws {
        guard CacheStamp(image.file) == image.stamp else { throw Problem("镜像已变化，请重新生成。") }
        file = try FileHandle(forReadingFrom: image.file)
        bytes = image.bytes
    }
    @objc(produceDataForTrack:intoBuffer:length:atAddress:blockSize:ioFlags:)
    func produce(_ track: DRTrack, into buffer: UnsafeMutablePointer<CChar>, length: UInt32,
                 address: UInt64, blockSize: UInt32, flags: UnsafeMutablePointer<UInt32>?) -> UInt32 {
        guard blockSize == 2048, address < UInt64(bytes / 2048), length % 2048 == 0 else { return 0 }
        let offset = Int64(address) * 2048
        let count = Int(min(Int64(length), bytes - offset))
        var done = 0
        while done < count {
            let n = pread(file.fileDescriptor, buffer.advanced(by: done), count - done, offset + Int64(done))
            if n < 0 && errno == EINTR { continue }
            guard n > 0 else { return 0 }
            done += n
        }
        return UInt32(done)
    }
    func track(cd: Bool) throws -> DRTrack {
        guard let track = DRTrack(producer: self) else { throw Problem("无法建立数据轨。") }
        track.setProperties([DRTrackLengthKey: NSNumber(value: bytes / 2048), DRBlockSizeKey: 2048,
            DRBlockTypeKey: 8, DRDataFormKey: 16, DRTrackModeKey: cd ? 4 : 5, DRSessionFormatKey: 0,
            DRVerificationTypeKey: DRVerificationTypeProduceAgain])
        return track
    }
}

@MainActor final class OpticalJob {
    let device: DRDevice
    private var held = false
    var burn: DRBurn?
    private var erase: DRErase?
    private var producer: ImageProducer?
    private var activity: NSObjectProtocol?
    var verifying = false
    var status: [AnyHashable:Any] { burn?.status() ?? erase?.status() ?? [:] }

    init(target: OpticalTarget, image: PreparedImage?, kind: ProjectKind, rate: Double, full: Bool) throws {
        guard let d = Drive.devices().first(where: { $0.ioRegistryEntryPath() == target.id }),
              OpticalTarget.read(d) == target else { throw Problem("目标已变更，请重新核对。") }
        device = d
        if let error = target.issue(kind: kind, blocks: image?.blocks ?? 0, rate: rate) { throw Problem(error) }
        guard d.acquireExclusiveAccess() else { throw Problem("无法独占光驱，在系统弹窗选择「忽略」后重试。") }
        held = true
        do {
            guard let now = OpticalTarget.read(d), now.type == target.type, now.writable,
                  now.blank == target.blank, now.free == target.free,
                  now.mediaID == nil || now.mediaID == target.mediaID,
                  rate == 0 || now.rates.isEmpty || now.rates.contains(rate) else { throw Problem("锁定时盘片信息发生变化。") }
            activity = ProcessInfo.processInfo.beginActivity(options: [.userInitiated,.idleSystemSleepDisabled], reason: "Optical recording")
            if kind == .erase {
                guard now.mediaID == target.mediaID, now.erasable, let operation = DRErase(device: d) else {
                    throw Problem("无法确认原盘身份，已取消擦除。")
                }
                erase = operation
                operation.setEraseType(full ? DREraseTypeComplete : DREraseTypeQuick)
                operation.start()
            } else {
                guard let image, image.kind == kind, let operation = DRBurn(device: d) else { throw Problem("无法开始写入。") }
                let source = try ImageProducer(image)
                producer = source
                let track = try source.track(cd: target.isCD)
                var props: [AnyHashable:Any] = [DRBurnVerifyDiscKey:true,DRBurnAppendableKey:false,
                    DRBurnOverwriteDiscKey:false,DRBurnCompletionActionKey:DRBurnCompletionActionMount]
                if rate != 0 { props[DRBurnRequestedSpeedKey] = rate }
                operation.setProperties(props)
                burn = operation
                operation.writeLayout([track])
            }
        } catch { release(); throw error }
    }
    func release() {
        if held { device.releaseExclusiveAccess(); held = false }
        if let activity { ProcessInfo.processInfo.endActivity(activity); self.activity = nil }
    }
}
