import Compression
import Foundation

/// 本机引擎的「薄包 + 首次下载」。
///
/// iPhone 侧载只能装小包（27,000 个文件的完整包第三方签名工具签不过），所以引擎不随
/// App 打包：App 只带界面和原生部分，第一次进「本机引擎」模式时把引擎包下载到沙盒里，
/// 解压后由 `EnginePaths` 把 `/opt/dsh` 指过去。
///
/// 下载的是一份 zip（deflate），解压只支持 stored / deflate 两种，够用。
enum EngineBundle {
    /// 下载地址：优先用已配置的服务器，没有就用默认那台。
    /// 读的是 MainActor 隔离的配置，所以这个属性自己也在主线程上取。
    @MainActor
    static var remoteURL: URL {
        let base = RemoteDSH.shared.server ?? URL(string: "https://dsh.mmdl.top:3080")!
        return base.appendingPathComponent("_engine/engine.zip")
    }

    /// 解压后的目录；它会被挂成 `/opt/dsh`。
    static var root: URL { EnginePaths.data.appendingPathComponent("engine", isDirectory: true) }

    /// 引擎包的版本：换了包就加一，App 会重新下载覆盖。
    static let version = "2"
    private static var marker: URL { root.appendingPathComponent(".engine-version") }

    /// 版本对得上、入口文件也在，才算装好。
    static var installed: Bool {
        guard let text = try? String(contentsOf: marker, encoding: .utf8),
              text.trimmingCharacters(in: .whitespacesAndNewlines) == version else { return false }
        return FileManager.default.fileExists(atPath: root.appendingPathComponent("nodejs-project/main.mjs").path)
    }

    static func remove() {
        try? FileManager.default.removeItem(at: root)
    }

    enum Failure: LocalizedError {
        case http(Int)
        case zip(String)
        case disk

        var errorDescription: String? {
            switch self {
            case .http(let code): String(localized: "下载引擎失败（HTTP \(code)）")
            case .zip(let why): String(localized: "引擎包解压失败：\(why)")
            case .disk: String(localized: "磁盘空间不够，放不下引擎")
            }
        }
    }

    /// 下载并解压。`progress` 是 0…1，主线程回调。
    /// 地址由调用方在主线程取好传进来，解压本身不占用主线程。
    static func install(url: URL, progress: @escaping @MainActor (Double) -> Void) async throws {
        let zip = try await download(url, progress: progress)
        defer { try? FileManager.default.removeItem(at: zip) }
        try await extract(zip, to: root, progress: progress)
    }

    // MARK: - 下载

    private static func download(_ url: URL, progress: @escaping @MainActor (Double) -> Void) async throws -> URL {
        var request = URLRequest(url: url)
        request.timeoutInterval = 300
        // 交给系统下（快，而且不占主线程）；进度只分两段：下载中、解压中。
        let (temp, response) = try await URLSession.shared.download(for: request)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard status == 200 else { throw Failure.http(status) }

        let target = FileManager.default.temporaryDirectory.appendingPathComponent("dsh-engine.zip")
        try? FileManager.default.removeItem(at: target)
        try FileManager.default.moveItem(at: temp, to: target)
        await progress(0.9)
        return target
    }

    // MARK: - 解压

    private static func extract(_ zip: URL, to destination: URL, progress: @escaping @MainActor (Double) -> Void) async throws {
        let work = destination.deletingLastPathComponent().appendingPathComponent("engine.tmp", isDirectory: true)
        try? FileManager.default.removeItem(at: work)
        try FileManager.default.createDirectory(at: work, withIntermediateDirectories: true)

        let handle = try FileHandle(forReadingFrom: zip)
        defer { try? handle.close() }

        let entries = try ZipReader.entries(handle: handle)
        guard !entries.isEmpty else { throw Failure.zip("包里没有文件") }

        var done = 0
        for entry in entries {
            try Task.checkCancellation()
            let target = work.appendingPathComponent(entry.name)
            // 只许落在目标目录里。
            guard target.standardizedFileURL.path.hasPrefix(work.standardizedFileURL.path) else {
                throw Failure.zip("条目路径越界：\(entry.name)")
            }
            if entry.isDirectory {
                try FileManager.default.createDirectory(at: target, withIntermediateDirectories: true)
            } else {
                try FileManager.default.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
                let data = try ZipReader.read(entry, handle: handle)
                try data.write(to: target, options: .atomic)
            }
            done += 1
            if done % 400 == 0 {
                let fraction = Double(done) / Double(entries.count)
                await progress(0.9 + fraction * 0.1)
            }
        }

        // 解压完先自检：缺入口文件说明包是坏的，别让引擎去撞崩溃。
        guard FileManager.default.fileExists(atPath: work.appendingPathComponent("nodejs-project/main.mjs").path) else {
            try? FileManager.default.removeItem(at: work)
            throw Failure.zip("包里没有 nodejs-project/main.mjs")
        }
        try version.write(to: work.appendingPathComponent(".engine-version"), atomically: true, encoding: .utf8)

        // 换上去：先删旧的，再改名。
        try? FileManager.default.removeItem(at: destination)
        try FileManager.default.createDirectory(at: destination.deletingLastPathComponent(), withIntermediateDirectories: true)
        try FileManager.default.moveItem(at: work, to: destination)
        await progress(1)
    }
}

/// 最小 zip 读取器：只认 stored 和 deflate，不处理 zip64。
private enum ZipReader {
    struct Entry {
        let name: String
        let method: UInt16
        let compressed: Int
        let uncompressed: Int
        let localOffset: Int

        var isDirectory: Bool { name.hasSuffix("/") }
    }

    /// 从中央目录读出所有条目。
    static func entries(handle: FileHandle) throws -> [Entry] {
        let size = Int(try handle.seekToEnd())
        guard size > 22 else { throw EngineBundle.Failure.zip("文件太小") }

        // 末尾 64KB 里找 EOCD。
        let tailLength = min(size, 65_536)
        try handle.seek(toOffset: UInt64(size - tailLength))
        let tail = try handle.read(upToCount: tailLength) ?? Data()
        let base = size - tailLength

        var eocd = -1
        var i = tail.count - 22
        while i >= 0 {
            if tail.readUInt32(at: i) == 0x0605_4B50 { eocd = i; break }
            i -= 1
        }
        guard eocd >= 0 else { throw EngineBundle.Failure.zip("找不到中央目录") }

        let count = Int(tail.readUInt16(at: eocd + 10))
        let cdOffset = Int(tail.readUInt32(at: eocd + 16))

        // 中央目录从 cdOffset 一直到文件末尾（EOCD 就在它后面，解析时会自然停下）。
        try handle.seek(toOffset: UInt64(cdOffset))
        let directory = try handle.read(upToCount: max(0, size - cdOffset)) ?? Data()

        var entries: [Entry] = []
        entries.reserveCapacity(count)
        var offset = 0
        while offset + 46 <= directory.count {
            guard directory.readUInt32(at: offset) == 0x0201_4B50 else { break }
            let method = directory.readUInt16(at: offset + 10)
            let compressed = Int(directory.readUInt32(at: offset + 20))
            let uncompressed = Int(directory.readUInt32(at: offset + 24))
            let nameLength = Int(directory.readUInt16(at: offset + 28))
            let extraLength = Int(directory.readUInt16(at: offset + 30))
            let commentLength = Int(directory.readUInt16(at: offset + 32))
            let localOffset = Int(directory.readUInt32(at: offset + 42))
            guard offset + 46 + nameLength <= directory.count else { break }
            let name = String(decoding: directory[(offset + 46)..<(offset + 46 + nameLength)], as: UTF8.self)
            entries.append(Entry(name: name, method: method, compressed: compressed,
                                 uncompressed: uncompressed, localOffset: localOffset))
            offset += 46 + nameLength + extraLength + commentLength
        }
        return entries
    }

    /// 读出并解压一个条目。
    static func read(_ entry: Entry, handle: FileHandle) throws -> Data {
        try handle.seek(toOffset: UInt64(entry.localOffset))
        let header = try handle.read(upToCount: 30) ?? Data()
        guard header.count == 30, header.readUInt32(at: 0) == 0x0403_4B50 else {
            throw EngineBundle.Failure.zip("条目头坏了：\(entry.name)")
        }
        let nameLength = Int(header.readUInt16(at: 26))
        let extraLength = Int(header.readUInt16(at: 28))
        try handle.seek(toOffset: UInt64(entry.localOffset + 30 + nameLength + extraLength))
        guard let raw = try handle.read(upToCount: max(0, entry.compressed)) else {
            throw EngineBundle.Failure.zip("读不到：\(entry.name)")
        }
        switch entry.method {
        case 0:
            return raw
        case 8:
            return try inflate(raw, expected: entry.uncompressed)
        default:
            throw EngineBundle.Failure.zip("不支持的压缩方式 \(entry.method)：\(entry.name)")
        }
    }

    /// 原始 deflate 解压（zip 条目就是裸 deflate，没有 zlib/gzip 头）。
    private static func inflate(_ data: Data, expected: Int) throws -> Data {
        guard expected > 0 else { return Data() }
        var output = Data(count: expected)
        let written = output.withUnsafeMutableBytes { destination -> Int in
            guard let dst = destination.bindMemory(to: UInt8.self).baseAddress else { return 0 }
            return data.withUnsafeBytes { source -> Int in
                guard let src = source.bindMemory(to: UInt8.self).baseAddress else { return 0 }
                return compression_decode_buffer(dst, expected, src, data.count, nil, COMPRESSION_ZLIB)
            }
        }
        guard written == expected else {
            throw EngineBundle.Failure.zip("解压后大小不对（\(written)/\(expected)）")
        }
        return output
    }
}

private extension Data {
    func readUInt16(at offset: Int) -> UInt16 {
        guard offset + 2 <= count else { return 0 }
        return UInt16(self[startIndex + offset]) | UInt16(self[startIndex + offset + 1]) << 8
    }

    func readUInt32(at offset: Int) -> UInt32 {
        guard offset + 4 <= count else { return 0 }
        return UInt32(self[startIndex + offset])
            | UInt32(self[startIndex + offset + 1]) << 8
            | UInt32(self[startIndex + offset + 2]) << 16
            | UInt32(self[startIndex + offset + 3]) << 24
    }
}