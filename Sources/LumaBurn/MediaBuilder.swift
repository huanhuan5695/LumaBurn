import Foundation
import AVFoundation
import CryptoKit

enum ProjectKind: String, CaseIterable, Codable {
    case audio, mp3, data, image, video, rip, copy, erase
    var icon: String {
        switch self {
        case .audio: "music.note.list"
        case .mp3: "music.note"
        case .data: "folder.fill"
        case .image: "opticaldisc"
        case .video: "film"
        case .rip: "waveform"
        case .copy: "square.on.square"
        case .erase: "eraser"
        }
    }
    var acceptsFolder: Bool { self == .data || self == .mp3 || self == .copy || self == .rip }
}

struct PreparedImage {
    let file: URL
    let stamp: CacheStamp
    let digest: String
    let kind: ProjectKind
    var bytes: Int64 { Int64(stamp.bytes ?? 0) }
    var blocks: Int { Int(bytes / 2048) }
    func check() throws {
        guard stamp.valid, stamp == CacheStamp(file), try MediaBuilder.hash(file) == digest else {
            throw Problem("镜像已变化，请重新准备。")
        }
    }
    init(_ file: URL, kind: ProjectKind) throws {
        let stamp = CacheStamp(file)
        guard let size = stamp.bytes, size >= 17 * 2048, size % 2048 == 0, size <= 150_000_000_000 else {
            throw Problem("镜像大小无效，需 2,048 字节对齐的 ISO 或 UDF 光盘镜像。")
        }
        let handle = try FileHandle(forReadingFrom: file)
        defer { try? handle.close() }
        var signature = false
        for block in 16..<min(Int(size / 2048), 64) {
            try handle.seek(toOffset: UInt64(block * 2048 + 1))
            let id = try handle.read(upToCount: 5) ?? Data()
            if ["CD001", "NSR02", "NSR03"].contains(String(decoding: id, as: UTF8.self)) { signature = true; break }
        }
        guard signature else { throw Problem("未识别到 ISO 9660 或 UDF 描述符。") }
        self.file = file
        self.kind = kind
        self.stamp = stamp
        digest = try MediaBuilder.hash(file)
        guard stamp == CacheStamp(file) else { throw Problem("镜像正在修改。") }
    }
}

enum MediaBuilder {
    static let fm = FileManager.default
    typealias Update = @Sendable (String) -> Void

    static func hash(_ url: URL) throws -> String {
        let reader = try FileHandle(forReadingFrom: url)
        defer { try? reader.close() }
        var sha = SHA256()
        while let bytes = try reader.read(upToCount: 1024 * 1024), !bytes.isEmpty {
            try Task.checkCancellation()
            sha.update(data: bytes)
        }
        return sha.finalize().map { String(format: "%02x", $0) }.joined()
    }

    static func tool(_ name: String) -> URL? {
        let paths = ["/opt/homebrew/bin", "/usr/local/bin", "/Applications/Burn.app/Contents/Resources"]
        return paths.map { URL(fileURLWithPath: $0).appendingPathComponent(name) }
            .first { fm.isExecutableFile(atPath: $0.path) }
    }

    static func run(_ name: String, _ args: [String], in dir: URL, env: [String:String] = [:]) throws {
        let executable = name == "hdiutil" ? URL(fileURLWithPath: "/usr/bin/hdiutil") : tool(name)
        guard let executable else { throw Problem("缺少 \(name)，请按使用说明安装后再试。") }
        try Task.checkCancellation()
        let proc = Process()
        proc.executableURL = executable
        proc.arguments = args
        proc.currentDirectoryURL = dir
        proc.environment = ProcessInfo.processInfo.environment.merging(env) { _, new in new }
        let log = dir.appendingPathComponent(UUID().uuidString + ".log")
        try Data().write(to: log)
        let file = try FileHandle(forWritingTo: log)
        defer { try? file.close(); try? fm.removeItem(at: log) }
        proc.standardInput = FileHandle.nullDevice
        proc.standardOutput = file
        proc.standardError = file
        try proc.run()
        while proc.isRunning {
            if Task.isCancelled { proc.terminate(); proc.waitUntilExit(); throw CancellationError() }
            Thread.sleep(forTimeInterval: 0.08)
        }
        proc.waitUntilExit()
        guard proc.terminationStatus == 0 else {
            let failure = (try? Data(contentsOf: log)) ?? Data()
            throw Problem(name + " · " + String(decoding: failure.suffix(650), as: UTF8.self))
        }
    }

    // Copy file contents only. Never follow links into unrelated folders.
    static func stage(_ source: URL, to target: URL, update: Update) throws -> Int64 {
        try Task.checkCancellation()
        let attr = try source.resourceValues(forKeys: [.isRegularFileKey,.isDirectoryKey,.isSymbolicLinkKey,.fileSizeKey])
        guard source.isFileURL, attr.isSymbolicLink != true, !fm.fileExists(atPath: target.path) else {
            throw Problem("同名项目或符号链接，请检查 \(source.lastPathComponent)")
        }
        if attr.isDirectory == true {
            guard !target.resolvingSymlinksInPath().path.hasPrefix(source.resolvingSymlinksInPath().path + "/"),
                  source.path != "/" else { throw Problem("请单独选择要备份的子文件夹。") }
            try fm.createDirectory(at: target, withIntermediateDirectories: false)
            let files = try fm.contentsOfDirectory(at: source, includingPropertiesForKeys: nil)
            var maxSize: Int64 = 0
            for item in files where item.lastPathComponent != ".DS_Store" {
                let n = try stage(item, to: target.appendingPathComponent(item.lastPathComponent), update: update)
                maxSize = max(maxSize, n)
            }
            return maxSize
        }
        guard attr.isRegularFile == true, let size = attr.fileSize else { throw Problem("仅支持普通文件与目录。") }
        update(source.lastPathComponent)
        let before = CacheStamp(source)
        try fm.copyItem(at: source, to: target)
        guard try hash(source) == hash(target), before == CacheStamp(source) else { throw Problem("文件已变化，请重新准备。") }
        return Int64(size)
    }

    static func prepare(kind: ProjectKind, inputs: [URL], folder: URL, title: String, ntsc: Bool = false,
                        passthrough: Bool = false, update: Update = { _ in }) throws -> PreparedImage {
        guard !inputs.isEmpty, inputs.allSatisfy(\.isFileURL), ![.audio,.rip,.erase].contains(kind) else {
            throw Problem("请先添加本地文件。")
        }
        try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        let root = folder.appendingPathComponent("Content")
        let out = folder.appendingPathComponent("LumaBurn.iso")
        try fm.createDirectory(at: root, withIntermediateDirectories: false)
        defer { try? fm.removeItem(at: root) }
        let volume = String(title.uppercased().map { ("ABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789_").contains($0) ? $0 : "_" }.prefix(30))
        let label = volume.isEmpty ? "LUMABURN" : volume
        var fs = ["-iso","-joliet","-udf"]
        switch kind {
        case .image:
            guard inputs.count == 1, inputs[0].pathExtension.lowercased() == "iso" else { throw Problem("请选择单个 ISO 文件。") }
            _ = try stage(inputs[0], to: out, update: update)
        case .video:
            let region = ntsc ? "ntsc" : "pal"
            let size = ntsc ? "720:480" : "720:576"
            let env = ["VIDEO_FORMAT":region.uppercased()]
            var files = [String]()
            defer { for path in files { try? fm.removeItem(atPath: path) } }
            for (i, source) in inputs.enumerated() {
                update("\(i+1)/\(inputs.count)  " + source.lastPathComponent)
                let file = folder.appendingPathComponent("\(i).mpg").path
                files.append(file)
                let filter = "scale=\(size):force_original_aspect_ratio=decrease,pad=\(size):(ow-iw)/2:(oh-ih)/2"
                try run("ffmpeg", ["-nostdin","-v","error","-protocol_whitelist","file,pipe","-i",source.path,
                    "-target",region + "-dvd","-vf",filter,"-aspect","4:3","-ac","2",file], in: folder)
            }
            try run("dvdauthor", ["-o",root.path,"-t"] + files, in: folder, env: env)
            try run("dvdauthor", ["-o",root.path,"-T"], in: folder, env: env)
            try run("mkisofs", ["-dvd-video","-V",label,"-o",out.path,root.path], in: folder)
        case .mp3:
            let songs = try Audio.expand(inputs)
            for (i, source) in songs.enumerated() {
                update("\(i+1)/\(songs.count)  " + source.lastPathComponent)
                let name = String(source.deletingPathExtension().lastPathComponent.prefix(48))
                let file = root.appendingPathComponent(String(format: "%03d ",i+1) + name + ".mp3")
                if passthrough {
                    guard try AVAudioFile(forReading: source).fileFormat.streamDescription.pointee.mFormatID == kAudioFormatMPEGLayer3 else {
                        throw Problem("原样复制仅接受 MP3，请关闭原样复制后重试。")
                    }
                    _ = try stage(source, to: file, update: update)
                } else {
                    try run("ffmpeg", ["-nostdin","-v","error","-protocol_whitelist","file,pipe","-i",source.path,
                        "-map","0:a:0","-vn","-ar","44100","-ac","2","-c:a","libmp3lame","-b:a","320k",file.path], in: folder)
                }
                guard try AVAudioFile(forReading: file).length > 0 else { throw Problem("MP3 为空。") }
            }
            fs = ["-iso","-joliet"]
        case .data,.copy:
            var largest: Int64 = 0
            for input in inputs {
                let size = try stage(input, to: root.appendingPathComponent(input.lastPathComponent), update: update)
                largest = max(size, largest)
            }
            if largest >= 4_294_967_296 { fs = ["-udf"] }
        default: throw Problem("项目类型错误")
        }
        if kind != .image && kind != .video {
            update("ISO / UDF")
            try run("hdiutil", ["makehybrid","-o",out.path,root.path,"-default-volume-name",label] + fs, in: folder)
        }
        update("SHA-256")
        return try PreparedImage(out, kind: kind)
    }

    static func rip(_ inputs: [URL], into destination: URL, update: Update) throws -> [URL] {
        let tracks = try Audio.expand(inputs)
        var results = [URL]()
        let temp = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try fm.createDirectory(at: temp, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: temp) }
        for (index,url) in tracks.enumerated() {
            try Task.checkCancellation()
            update("\(index+1)/\(tracks.count)  " + url.lastPathComponent)
            let song = try Audio.convert(url, into: temp)
            defer { song.discard() }
            let file = destination.appendingPathComponent(String(format: "%02d ",index+1) + song.name + ".wav")
            try Audio.exportWAV(song, to: file, protecting: tracks, replaceExisting: false)
            results.append(file)
        }
        return results
    }
}
