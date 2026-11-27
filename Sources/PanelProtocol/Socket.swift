import Darwin
import Foundation

public func connectSocket(_ path: String, timeout seconds: Int = 2) -> Int32? {
    let fd = socket(AF_UNIX, SOCK_STREAM, 0)
    guard fd >= 0 else { return nil }
    var timeout = timeval(tv_sec: seconds, tv_usec: 0)
    setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &timeout, socklen_t(MemoryLayout<timeval>.size))
    setsockopt(fd, SOL_SOCKET, SO_SNDTIMEO, &timeout, socklen_t(MemoryLayout<timeval>.size))
    var address = sockaddr_un()
    address.sun_family = sa_family_t(AF_UNIX)
    guard putPath(path, into: &address) else {
        close(fd)
        return nil
    }
    let connected = withUnsafePointer(to: &address) { pointer in
        pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) { sa in
            connect(fd, sa, socklen_t(MemoryLayout<sockaddr_un>.size))
        }
    }
    guard connected == 0 else {
        close(fd)
        return nil
    }
    return fd
}

public func bindSocket(_ path: String) -> Int32? {
    unlink(path)
    let fd = socket(AF_UNIX, SOCK_STREAM, 0)
    guard fd >= 0 else { return nil }
    var address = sockaddr_un()
    address.sun_family = sa_family_t(AF_UNIX)
    guard putPath(path, into: &address) else {
        close(fd)
        return nil
    }
    let bound = withUnsafePointer(to: &address) { pointer in
        pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) { sa in
            bind(fd, sa, socklen_t(MemoryLayout<sockaddr_un>.size))
        }
    }
    guard bound == 0, listen(fd, 4) == 0 else {
        close(fd)
        return nil
    }
    var gid: gid_t = 20
    if let group = getgrnam("staff") {
        gid = group.pointee.gr_gid
    }
    _ = path.withCString { chown($0, 0, gid) }
    _ = path.withCString { chmod($0, 0o660) }
    return fd
}

public func writeAll(_ fd: Int32, _ data: Data) -> Bool {
    var rest = data
    while !rest.isEmpty {
        let count = rest.withUnsafeBytes { buffer -> Int in
            guard let base = buffer.baseAddress else { return -1 }
            return Darwin.write(fd, base, buffer.count)
        }
        if count <= 0 { return false }
        rest.removeFirst(count)
    }
    return true
}

public func readLine(_ fd: Int32, limit: Int = 16384) -> String? {
    var bytes: [UInt8] = []
    bytes.reserveCapacity(128)
    var byte: UInt8 = 0
    while bytes.count < limit {
        let count = Darwin.read(fd, &byte, 1)
        if count < 0 { return nil }
        if count == 0 { break }
        if byte == 10 { break }
        if byte != 13 { bytes.append(byte) }
    }
    guard !bytes.isEmpty else { return nil }
    return String(bytes: bytes, encoding: .utf8)
}

private func putPath(_ path: String, into address: inout sockaddr_un) -> Bool {
    let bytes = Array(path.utf8)
    guard bytes.count < 104 else { return false }
    withUnsafeMutablePointer(to: &address.sun_path) { pointer in
        pointer.withMemoryRebound(to: UInt8.self, capacity: 104) { raw in
            for (index, byte) in bytes.enumerated() {
                raw[index] = byte
            }
            raw[bytes.count] = 0
        }
    }
    return true
}
