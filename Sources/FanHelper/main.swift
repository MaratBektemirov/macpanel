import Darwin
import Foundation
import PanelProtocol

let smc = SMC()
if let error = smc.open() {
    FileHandle.standardError.write(Data("\(error)\n".utf8))
    exit(1)
}

if CommandLine.arguments.count > 1 {
    let response = perform(CommandLine.arguments)
    print(encode(response))
    exit(response.ok ? 0 : 1)
}

guard geteuid() == 0 else {
    FileHandle.standardError.write(Data("Helper must run as root\n".utf8))
    exit(1)
}

guard let server = bindSocket(helperSocketPath) else {
    FileHandle.standardError.write(Data("Could not open socket \(helperSocketPath)\n".utf8))
    exit(1)
}

FileHandle.standardError.write(Data("Listening on \(helperSocketPath)\n".utf8))
while true {
    let client = accept(server, nil, nil)
    if client < 0 { continue }
    var timeout = timeval(tv_sec: 2, tv_usec: 0)
    setsockopt(client, SOL_SOCKET, SO_RCVTIMEO, &timeout, socklen_t(MemoryLayout<timeval>.size))
    if let line = readLine(client) {
        let response = performLine(line)
        _ = writeAll(client, Data(encode(response).utf8) + Data([10]))
    }
    close(client)
}

func perform(_ arguments: [String]) -> HelperResponse {
    switch arguments.dropFirst().first {
    case "status", "ping":
        return status(includeVersion: arguments.dropFirst().first == "ping")
    case "auto":
        return setAuto(id: arguments.dropFirst(2).first.flatMap(Int.init))
    case "manual":
        guard arguments.count >= 4, let fan = Int(arguments[2]), let rpm = Double(arguments[3]) else {
            return HelperResponse(ok: false, error: "Fan index and speed are required")
        }
        return setManual(id: fan, rpm: rpm)
    default:
        return HelperResponse(ok: false, error: "Unknown command")
    }
}

func performLine(_ line: String) -> HelperResponse {
    guard let data = line.data(using: .utf8),
          let request = try? JSONDecoder().decode(HelperRequest.self, from: data) else {
        return HelperResponse(ok: false, error: "Bad request")
    }
    switch request.op {
    case "ping":
        return HelperResponse(ok: true, version: helperProtocolVersion)
    case "status":
        return status(includeVersion: false)
    case "auto":
        return setAuto(id: request.id)
    case "manual":
        guard let rpm = request.rpm else {
            return HelperResponse(ok: false, error: "Speed was not set")
        }
        return setManual(id: request.id ?? 0, rpm: rpm)
    default:
        return HelperResponse(ok: false, error: "Unknown command")
    }
}

func status(includeVersion: Bool) -> HelperResponse {
    do {
        let count = try smc.fanCount()
        var fans: [FanStatus] = []
        for index in 0..<count {
            guard let modeKey = smc.modeKey(for: index) else {
                return HelperResponse(ok: false, error: "No mode key for fan \(index + 1)")
            }
            fans.append(try smc.readFan(index, modeKey: modeKey))
        }
        return HelperResponse(ok: true, version: includeVersion ? helperProtocolVersion : nil, fans: fans)
    } catch let SMCError.message(text) {
        return HelperResponse(ok: false, error: text)
    } catch {
        return HelperResponse(ok: false, error: "SMC read failed")
    }
}

func setManual(id: Int, rpm requested: Double) -> HelperResponse {
    do {
        guard let modeKey = smc.modeKey(for: id) else {
            return HelperResponse(ok: false, error: "Fan not found")
        }
        let current = try smc.readFan(id, modeKey: modeKey)
        let lower = min(current.min, current.max)
        let upper = max(current.min, current.max)
        let rpm = min(max(requested, lower), upper)
        try smc.setManualFan(id, rpm: rpm)
        return status(includeVersion: false)
    } catch let SMCError.message(text) {
        return HelperResponse(ok: false, error: text)
    } catch {
        return HelperResponse(ok: false, error: "Could not set fan speed")
    }
}

func setAuto(id: Int?) -> HelperResponse {
    do {
        let count = try smc.fanCount()
        let fans = id.map { [$0] } ?? Array(0..<count)
        for fan in fans {
            try smc.setAutoFan(fan)
        }
        return status(includeVersion: false)
    } catch let SMCError.message(text) {
        return HelperResponse(ok: false, error: text)
    } catch {
        return HelperResponse(ok: false, error: "Could not return to automatic mode")
    }
}

func encode(_ response: HelperResponse) -> String {
    let data = (try? JSONEncoder().encode(response)) ?? Data(#"{"ok":false,"error":"encode"}"#.utf8)
    return String(data: data, encoding: .utf8) ?? #"{"ok":false}"#
}
