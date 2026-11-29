import Foundation
#if canImport(Darwin)
import Darwin
#else
import Glibc
#endif

/// One C++ class seen on FM's heap: its vtable, how many objects use it, and the sub-object offset
/// (how far into the complete object this vtable pointer sits).
public struct VTableInfo: Sendable {
    public let vtable: UInt64
    public let count: UInt64
    public let subObject: Int
    public let name: String?
}

public struct Census: Sendable {
    public let classes: [VTableInfo]
    public let heapBytes: UInt64
    public let unreadBytes: UInt64
    public let regions: Int
    public let ms: Int
}

/// What the scanner needs from a running game: a census of classes, the objects of given classes,
/// and bytes in bulk. The live game answers through the agent; tests use an in-memory fake.
public protocol MemorySource: AnyObject {
    func census(engineFilter: String) throws -> Census
    /// Addresses whose 8 bytes equal one of `vtables`, with the index of the vtable matched.
    func find(_ vtables: [UInt64]) throws -> [(address: UInt64, index: Int)]
    /// Each request's bytes, or nil when nothing there could be read.
    func gather(_ requests: [(address: UInt64, length: Int)]) throws -> [[UInt8]?]
}

public enum AgentError: Error, LocalizedError {
    case notRunning, io(String), agent(String), protocolError(String)
    public var errorDescription: String? {
        switch self {
        case .notRunning: "Football Manager isn't running with the Pitchside reader."
        case .io(let s): "Connection to the game failed: \(s)"
        case .agent(let s): "The game reader reported: \(s)"
        case .protocolError(let s): "Unexpected reply from the game reader: \(s)"
        }
    }
}

public struct AgentHello: Sendable {
    public let version: Int
    public let pid: Int
    public let executable: String
}

/// Client for the agent's Unix socket (see agent/pitchside_agent.c for the protocol).
public final class AgentClient: MemorySource {
    public static var defaultSocketPath: String {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/Pitchside/agent.sock").path
    }

    private let fd: Int32

    public init(socketPath: String = AgentClient.defaultSocketPath, timeoutSeconds: Int = 120) throws {
        let s = socket(AF_UNIX, Int32(SOCK_STREAM_VALUE), 0)
        guard s >= 0 else { throw AgentError.io("socket") }
        var addr = sockaddr_un()
        addr.sun_family = sa_family_t(AF_UNIX)
        let bytes = Array(socketPath.utf8)
        let cap = MemoryLayout.size(ofValue: addr.sun_path)
        guard bytes.count < cap else { close(s); throw AgentError.io("socket path too long") }
        withUnsafeMutableBytes(of: &addr.sun_path) { raw in
            raw.copyBytes(from: bytes)
            raw[bytes.count] = 0
        }
        var tv = timeval(tv_sec: timeoutSeconds, tv_usec: 0)
        setsockopt(s, SOL_SOCKET, SO_RCVTIMEO, &tv, socklen_t(MemoryLayout<timeval>.size))
        #if canImport(Darwin)
        var one: Int32 = 1
        setsockopt(s, SOL_SOCKET, SO_NOSIGPIPE, &one, socklen_t(MemoryLayout<Int32>.size))
        #endif
        let ok = withUnsafePointer(to: &addr) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                connect(s, $0, socklen_t(MemoryLayout<sockaddr_un>.size))
            }
        }
        guard ok == 0 else { close(s); throw AgentError.notRunning }
        fd = s
    }

    deinit { close(fd) }

    /// True when FM is running with the agent (a quick ping).
    public static func isRunning(socketPath: String = AgentClient.defaultSocketPath) -> Bool {
        guard FileManager.default.fileExists(atPath: socketPath),
              let c = try? AgentClient(socketPath: socketPath, timeoutSeconds: 2) else { return false }
        return (try? c.request([UInt8(ascii: "P")])) == Array("pong".utf8)
    }

    public func hello() throws -> AgentHello {
        let r = try request([UInt8(ascii: "H")])
        guard let o = try? JSONSerialization.jsonObject(with: Data(r)) as? [String: Any] else {
            throw AgentError.protocolError("hello")
        }
        return AgentHello(version: o["version"] as? Int ?? 0, pid: o["pid"] as? Int ?? 0, executable: o["exe"] as? String ?? "")
    }

    public func census(engineFilter: String) throws -> Census {
        var p: [UInt8] = [UInt8(ascii: "C")]
        let f = Array(engineFilter.utf8.prefix(255))
        p.append(contentsOf: le(UInt16(f.count)))
        p.append(contentsOf: f)
        let r = try request(p)
        var rd = Reader(r)
        let heap = try rd.u64(), unread = try rd.u64(), regions = Int(try rd.u32()), ms = Int(try rd.u32())
        let n = Int(try rd.u32())
        var classes: [VTableInfo] = []
        classes.reserveCapacity(n)
        for _ in 0..<n {
            let vt = try rd.u64(), count = try rd.u64()
            let ott = Int64(bitPattern: try rd.u64())
            let len = Int(try rd.u16())
            let name = try rd.bytes(len)
            classes.append(VTableInfo(vtable: vt, count: count, subObject: Int(-ott),
                                      name: len == 0 ? nil : String(decoding: name, as: UTF8.self)))
        }
        return Census(classes: classes, heapBytes: heap, unreadBytes: unread, regions: regions, ms: ms)
    }

    public func find(_ vtables: [UInt64]) throws -> [(address: UInt64, index: Int)] {
        var p: [UInt8] = [UInt8(ascii: "F")]
        p.append(contentsOf: le(UInt32(vtables.count)))
        for v in vtables { p.append(contentsOf: le(v)) }
        let r = try request(p)
        var rd = Reader(r)
        let n = Int(try rd.u32())
        var out: [(address: UInt64, index: Int)] = []
        out.reserveCapacity(n)
        for _ in 0..<n { out.append((try rd.u64(), Int(try rd.u32()))) }
        return out
    }

    public func gather(_ requests: [(address: UInt64, length: Int)]) throws -> [[UInt8]?] {
        var out: [[UInt8]?] = []
        out.reserveCapacity(requests.count)
        // Keep each round trip to a few MB.
        var i = 0
        while i < requests.count {
            var j = i, bytes = 0
            while j < requests.count, j - i < 20000, bytes + requests[j].length < (16 << 20) {
                bytes += requests[j].length + 1; j += 1
            }
            if j == i { j = i + 1 }
            var p: [UInt8] = [UInt8(ascii: "G")]
            p.reserveCapacity(5 + (j - i) * 12)
            p.append(contentsOf: le(UInt32(j - i)))
            for k in i..<j {
                p.append(contentsOf: le(requests[k].address))
                p.append(contentsOf: le(UInt32(max(0, requests[k].length))))
            }
            let r = try request(p)
            var rd = Reader(r)
            for k in i..<j {
                let ok = try rd.u8()
                let b = try rd.bytes(max(0, requests[k].length))
                out.append(ok == 0 ? nil : b)
            }
            i = j
        }
        return out
    }

    // MARK: framing

    func request(_ payload: [UInt8]) throws -> [UInt8] {
        var frame = le(UInt32(payload.count))
        frame.append(contentsOf: payload)
        try frame.withUnsafeBytes { try writeAll($0) }
        let head = try readExactly(4)
        let len = Int(UInt32(head[0]) | UInt32(head[1]) << 8 | UInt32(head[2]) << 16 | UInt32(head[3]) << 24)
        guard len >= 1 else { throw AgentError.protocolError("empty reply") }
        let body = try readExactly(len)
        if body[0] != 0 { throw AgentError.agent(String(decoding: body[1...], as: UTF8.self)) }
        return Array(body[1...])
    }

    private func writeAll(_ raw: UnsafeRawBufferPointer) throws {
        var off = 0
        while off < raw.count {
            let n = write(fd, raw.baseAddress! + off, raw.count - off)
            if n < 0 { if errno == EINTR { continue }; throw AgentError.io("write \(errno)") }
            off += n
        }
    }

    private func readExactly(_ n: Int) throws -> [UInt8] {
        var buf = [UInt8](repeating: 0, count: n)
        var off = 0
        try buf.withUnsafeMutableBytes { raw in
            while off < n {
                let r = read(fd, raw.baseAddress! + off, n - off)
                if r < 0 { if errno == EINTR { continue }; throw AgentError.io("read \(errno)") }
                if r == 0 { throw AgentError.io("closed") }
                off += r
            }
        }
        return buf
    }

    private func le<T: FixedWidthInteger>(_ v: T) -> [UInt8] { withUnsafeBytes(of: v.littleEndian) { Array($0) } }

    struct Reader {
        let b: [UInt8]
        var i = 0
        init(_ b: [UInt8]) { self.b = b }
        mutating func bytes(_ n: Int) throws -> [UInt8] {
            guard i + n <= b.count else { throw AgentError.protocolError("short reply") }
            defer { i += n }
            return Array(b[i..<(i + n)])
        }
        mutating func u8() throws -> UInt8 { try bytes(1)[0] }
        mutating func u16() throws -> UInt16 { let x = try bytes(2); return UInt16(x[0]) | UInt16(x[1]) << 8 }
        mutating func u32() throws -> UInt32 { let x = try bytes(4); return x.enumerated().reduce(0) { $0 | UInt32($1.element) << (8 * $1.offset) } }
        mutating func u64() throws -> UInt64 { let x = try bytes(8); return x.enumerated().reduce(0) { $0 | UInt64($1.element) << (8 * $1.offset) } }
    }
}

#if canImport(Darwin)
private let SOCK_STREAM_VALUE = SOCK_STREAM
#else
private let SOCK_STREAM_VALUE = Int32(SOCK_STREAM.rawValue)
#endif
