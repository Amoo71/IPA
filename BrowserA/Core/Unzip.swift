import Compression
import Foundation

/// Unpacks ZIP files of any size piece by piece: the archive is mapped, never loaded into memory.
enum Unzip {
    struct Bad: Error {}

    static func run(_ zip: URL, to dir: URL) throws -> Int {
        let d = try Data(contentsOf: zip, options: .alwaysMapped)
        func u16(_ o: Int) throws -> Int { guard o >= 0, o + 2 <= d.count else { throw Bad() }; return Int(d[o]) | Int(d[o + 1]) << 8 }
        func u32(_ o: Int) throws -> Int { try u16(o) | u16(o + 2) << 16 }
        func u64(_ o: Int) throws -> Int { let h = try u32(o + 4); guard h < 1 << 20 else { throw Bad() }; return try u32(o) | h << 32 }
        var e = d.count - 22
        while e >= max(0, d.count - 65_600), try u32(e) != 0x0605_4b50 { e -= 1 }
        guard e >= 0, try u32(e) == 0x0605_4b50 else { throw Bad() }
        var count = try u16(e + 10), p = try u32(e + 16)
        if e >= 20, try u32(e - 20) == 0x0706_4b50 {                       // ZIP64: big archives
            let z = try u64(e - 20 + 8)
            if try u32(z) == 0x0606_4b50 { count = try u64(z + 32); p = try u64(z + 48) }
        }
        let fm = FileManager.default, rootPath = dir.standardizedFileURL.path
        try fm.createDirectory(at: dir, withIntermediateDirectories: true)
        var n = 0
        for _ in 0..<count {
            guard try u32(p) == 0x0201_4b50 else { throw Bad() }
            let flags = try u16(p + 8), method = try u16(p + 10), nl = try u16(p + 28), xl = try u16(p + 30), cl = try u16(p + 32)
            var comp = try u32(p + 20), size = try u32(p + 24), local = try u32(p + 42)
            guard p + 46 + nl + xl <= d.count else { throw Bad() }
            let name = String(decoding: d[(p + 46)..<(p + 46 + nl)], as: UTF8.self)
            var x = p + 46 + nl
            let xe = x + xl
            while x + 4 <= xe {
                let id = try u16(x), len = try u16(x + 2)
                if id == 1 {
                    var o = x + 4
                    if size == 0xFFFF_FFFF { size = try u64(o); o += 8 }
                    if comp == 0xFFFF_FFFF { comp = try u64(o); o += 8 }
                    if local == 0xFFFF_FFFF { local = try u64(o) }
                }
                x += 4 + len
            }
            p += 46 + nl + xl + cl
            guard flags & 1 == 0 else { throw Bad() }                       // encrypted
            let out = dir.appendingPathComponent(name).standardizedFileURL
            guard out.path == rootPath || out.path.hasPrefix(rootPath + "/") else { continue }      // "../" tricks
            if name.hasSuffix("/") { try fm.createDirectory(at: out, withIntermediateDirectories: true); continue }
            try fm.createDirectory(at: out.deletingLastPathComponent(), withIntermediateDirectories: true)
            guard try u32(local) == 0x0403_4b50 else { throw Bad() }
            let start = try local + 30 + u16(local + 26) + u16(local + 28)
            guard start + comp <= d.count, fm.createFile(atPath: out.path, contents: nil) else { throw Bad() }
            let h = try FileHandle(forWritingTo: out)
            defer { try? h.close() }
            var pos = start
            let end = start + comp, step = 1 << 20
            if method == 0 {
                while pos < end { let q = min(end, pos + step); try h.write(contentsOf: d[pos..<q]); pos = q }
            } else if method == 8 {
                let f = try InputFilter<Data>(.decompress, using: .zlib) { want in
                    guard pos < end else { return nil }
                    let q = min(end, pos + max(want, 65_536)); defer { pos = q }
                    return d.subdata(in: pos..<q)
                }
                while let c = try f.readData(ofLength: step), !c.isEmpty { try h.write(contentsOf: c) }
            } else { throw Bad() }
            n += 1
        }
        return n
    }
}
