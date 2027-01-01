import Foundation

enum Disk {
    static func space(at path: String = NSHomeDirectory()) -> (free: Int64, total: Int64) {
        var s = statfs()
        guard statfs(path, &s) == 0 else { return (0, 0) }
        return (Int64(s.f_bavail) * Int64(s.f_bsize), Int64(s.f_blocks) * Int64(s.f_bsize))
    }

    /// The path with every symlink resolved, as `lsof` reports it.
    static func real(_ path: String) -> String {
        guard let r = realpath(path, nil) else { return path }
        defer { free(r) }
        return String(cString: r)
    }

    static func isInside(_ path: String, _ parent: String) -> Bool {
        path == parent || path.hasPrefix(parent.hasSuffix("/") ? parent : parent + "/")
    }

    static func isSymlink(_ path: String) -> Bool {
        var s = stat()
        return lstat(path, &s) == 0 && (s.st_mode & S_IFMT) == S_IFLNK
    }

    static func isDirectory(_ path: String) -> Bool {
        var s = stat()
        return lstat(path, &s) == 0 && (s.st_mode & S_IFMT) == S_IFDIR
    }

    /// Space that deleting a folder would really give back. Copies that share storage with a file
    /// somewhere else (APFS clones, hard links) don't count, so this can be lower than Finder's number.
    static func reclaimable(_ path: String) -> Int64 {
        guard let c = strdup(path) else { return 0 }
        defer { free(c) }
        var argv: [UnsafeMutablePointer<CChar>?] = [c, nil]
        guard let fts = fts_open(&argv, FTS_PHYSICAL | FTS_NOCHDIR | FTS_XDEV, nil) else { return 0 }
        defer { fts_close(fts) }
        var total: Int64 = 0
        var linked: [UInt64: (seen: UInt16, links: UInt16, size: Int64)] = [:]
        while let e = fts_read(fts) {
            let info = Int32(e.pointee.fts_info)
            guard info == FTS_F || info == FTS_SL || info == FTS_DEFAULT, let st = e.pointee.fts_statp else { continue }
            let allocated = Int64(st.pointee.st_blocks) * 512
            if allocated == 0 { continue }
            if st.pointee.st_nlink > 1 {
                let old = linked[st.pointee.st_ino]
                linked[st.pointee.st_ino] = ((old?.seen ?? 0) + 1, UInt16(st.pointee.st_nlink), allocated)
            } else {
                total += min(allocated, privateSize(e.pointee.fts_path) ?? allocated)
            }
        }
        for l in linked.values where l.seen >= l.links { total += l.size }
        return total
    }

    private static func privateSize(_ path: UnsafePointer<CChar>) -> Int64? {
        var list = attrlist()
        list.bitmapcount = u_short(ATTR_BIT_MAP_COUNT)
        list.forkattr = attrgroup_t(0x8) // ATTR_CMNEXT_PRIVATESIZE
        var buf = [UInt8](repeating: 0, count: 32)
        let options = UInt32(FSOPT_NOFOLLOW) | UInt32(0x20) // FSOPT_ATTR_CMN_EXTENDED
        let rc = buf.withUnsafeMutableBytes { getattrlist(path, &list, $0.baseAddress!, $0.count, options) }
        guard rc == 0 else { return nil }
        return buf.withUnsafeBytes { raw in
            raw.loadUnaligned(as: UInt32.self) >= 12 ? raw.loadUnaligned(fromByteOffset: 4, as: Int64.self) : nil
        }
    }
}
