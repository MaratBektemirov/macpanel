import Foundation

public let helperProtocolVersion = 2
public let helperSocketPath = "/var/run/macpanel-fan.sock"

public struct HelperRequest: Codable {
    public var op: String
    public var id: Int?
    public var rpm: Double?

    public init(op: String, id: Int? = nil, rpm: Double? = nil) {
        self.op = op
        self.id = id
        self.rpm = rpm
    }
}

public struct FanStatus: Codable, Equatable {
    public var id: Int
    public var rpm: Double
    public var min: Double
    public var max: Double
    public var target: Double
    public var mode: Int

    public init(id: Int, rpm: Double, min: Double, max: Double, target: Double, mode: Int) {
        self.id = id
        self.rpm = rpm
        self.min = min
        self.max = max
        self.target = target
        self.mode = mode
    }

    public var manual: Bool { mode == 1 }
}

public struct HelperResponse: Codable {
    public var ok: Bool
    public var error: String?
    public var version: Int?
    public var fans: [FanStatus]?

    public init(ok: Bool, error: String? = nil, version: Int? = nil, fans: [FanStatus]? = nil) {
        self.ok = ok
        self.error = error
        self.version = version
        self.fans = fans
    }
}

public enum HelperClient {
    public static func send(_ request: HelperRequest) -> HelperResponse {
        let wait = request.op == "manual" ? MachineProfile.Fan.manualCommandTimeout : 2
        guard let fd = connectSocket(helperSocketPath, timeout: wait) else {
            return HelperResponse(ok: false, error: "Helper is not running")
        }
        defer { close(fd) }
        do {
            let data = try JSONEncoder().encode(request)
            guard writeAll(fd, data + Data([10])) else {
                return HelperResponse(ok: false, error: "Lost connection to the helper")
            }
            guard let line = readLine(fd), let body = line.data(using: .utf8) else {
                return HelperResponse(ok: false, error: "Empty helper response")
            }
            return try JSONDecoder().decode(HelperResponse.self, from: body)
        } catch {
            return HelperResponse(ok: false, error: "Unreadable helper response")
        }
    }
}
