import Foundation

// A user-selected editing margin, independent of CD-DA encoding and the drive's
// hard capacity. All comparisons and track boundaries use whole CD sectors.
struct CapacityGuide {
    enum State { case within, caution, over }
    static let options = [1, 2, 3, 5]
    static let defaultMinutes = 2
    static let preferenceKey = "audioCDReserveMinutes"

    let capacity: Int
    let used: Int
    let limit: Int
    let firstBeyondLine: Int?
    let firstBeyondDisc: Int?
    let pauseBlocks: Int
    let songBlocks: Int

    init?(_ plan: Plan, reserveMinutes: Int) {
        guard plan.capacity > 0 else { return nil }
        let minutes = Self.options.contains(reserveMinutes) ? reserveMinutes : Self.defaultMinutes
        capacity = plan.capacity
        limit = max(0, plan.capacity - minutes * 60 * 75)
        var position = 0, pauses = 0
        var crossing: Int?, overflow: Int?
        for i in plan.songs.indices {
            let pause = plan.pause(before: i) * 75
            pauses += pause
            position += pause + plan.songs[i].blocks
            if position > limit && crossing == nil { crossing = i }
            if position > capacity && overflow == nil { overflow = i }
        }
        used = position
        pauseBlocks = pauses
        songBlocks = position - pauses
        firstBeyondLine = crossing
        firstBeyondDisc = overflow
    }

    var state: State { used > capacity ? .over : used > limit ? .caution : .within }
    var fraction: Double { Double(used) / Double(capacity) }
    var lineFraction: Double { Double(limit) / Double(capacity) }
    var limitText: String { Self.clock(limit) }
    var reduceBy: String { timecode(Double(max(0, used - limit)) / 75, roundUp: true) }

    static func clock(_ blocks: Int) -> String {
        let whole = timecode(Double(blocks / 75))
        let remainder = blocks % 75
        return remainder == 0 ? whole : whole + String(format: ".%02d", (remainder * 100 + 37) / 75)
    }

    var distanceText: String {
        if used > capacity { return "超容量 " + Self.clock(used - capacity) }
        if used > limit { return "超线 " + Self.clock(used - limit) }
        if used == limit { return "已到安全线" }
        return "距线 " + Self.clock(limit - used)
    }

    var warningText: String {
        guard let i = firstBeyondLine else { return "" }
        let action = pauseBlocks >= used - limit ? "可缩短曲间停顿" : "建议减少总时长"
        return "第 \(i+1) 轨起超线，读盘稳定性无法保证。\(action) \(reduceBy)。"
    }

    var advice: String {
        if let i = firstBeyondDisc {
            return "第 \(i+1) 轨起超容量，无法写入。减少 \(reduceBy) 可回到安全线内。"
        }
        guard let i = firstBeyondLine else { return "已预留 " + Self.clock(capacity - limit) + "。" }
        if pauseBlocks >= used - limit {
            return "第 \(i+1) 轨起超线。可将曲间停顿合计缩短 \(reduceBy)。"
        }
        if i == 0 { return "首轨已超线。建议减少 \(reduceBy) 或换用容量更大的 CD-R。" }
        return "建议减少 \(reduceBy)，或从第 \(i+1) 轨开始移到下一张盘。"
    }

    var check: Check {
        switch state {
        case .within: return Check("安全线", limitText + " · " + distanceText)
        case .caution: return Check("安全线", limitText + " · " + distanceText + "，读盘稳定性无法保证。建议减少 " + reduceBy + " 或刻后完整回读。", .warning)
        case .over: return Check("盘片上限", advice, .blocked)
        }
    }
}
