import Foundation
import IOKit
import PanelProtocol

/// 80-byte AppleSMC user-client struct. Offsets match the system C layout on this Mac.
final class SMC {
    private var connection: io_connect_t = 0
    private let size = MachineProfile.SMCLayout.structSize
    private let commandKeyInfo = MachineProfile.SMCLayout.commandKeyInfo
    private let commandRead = MachineProfile.SMCLayout.commandRead
    private let commandWrite = MachineProfile.SMCLayout.commandWrite

    func open() -> String? {
        if connection != 0 { return nil }
        let service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching(MachineProfile.SMCLayout.service))
        guard service != 0 else { return "AppleSMC service not found" }
        let result = IOServiceOpen(service, mach_task_self_, 0, &connection)
        IOObjectRelease(service)
        guard result == KERN_SUCCESS else { return "Could not open AppleSMC (\(result))" }
        return nil
    }

    func fanCount() throws -> Int {
        let count = try readUInt8(MachineProfile.Fan.countKey)
        return Int(count)
    }

    func modeKey(for fan: Int) -> String? {
        MachineProfile.Fan.modeKeyCandidates(fan).first { keyExists($0) }
    }

    func readFan(_ fan: Int, modeKey: String) throws -> FanStatus {
        FanStatus(
            id: fan,
            rpm: try readNumber(MachineProfile.Fan.actualKey(fan)),
            min: try readNumber(MachineProfile.Fan.minimumKey(fan)),
            max: try readNumber(MachineProfile.Fan.maximumKey(fan)),
            target: try readNumber(MachineProfile.Fan.targetKey(fan)),
            mode: Int(try readUInt8(modeKey))
        )
    }

    /// Manual speed. Direct write first. `Ftst` only if that write is rejected.
    func setManualFan(_ fan: Int, rpm: Double) throws {
        guard let modeKey = modeKey(for: fan) else { throw SMCError.message("Fan not found") }
        do {
            try writeMode(MachineProfile.Fan.manualMode, key: modeKey)
        } catch let first {
            try unlockAndRetry(modeKey, after: first)
        }
        try writeTarget(rpm, fan: fan)
    }

    func setAutoFan(_ fan: Int) throws {
        guard let modeKey = modeKey(for: fan) else { return }
        try writeMode(MachineProfile.Fan.autoMode, key: modeKey)
        releaseTestIfIdle()
    }

    func writeMode(_ mode: UInt8, key: String) throws {
        try write(key, bytes: [mode])
        for _ in 0..<10 {
            if try readUInt8(key) == mode { return }
            Thread.sleep(forTimeInterval: 0.05)
        }
        throw SMCError.message("The system rejected the fan mode")
    }

    func writeTarget(_ rpm: Double, fan: Int) throws {
        var value = Float(rpm)
        let bytes = withUnsafeBytes(of: &value) { Array($0) }
        try write(MachineProfile.Fan.targetKey(fan), bytes: bytes)
    }

    private func unlockAndRetry(_ modeKey: String, after first: Error) throws {
        guard keyExists(MachineProfile.Fan.testKey) else { throw first }
        do {
            try write(MachineProfile.Fan.testKey, bytes: [MachineProfile.Fan.testEngaged])
            try waitUntilReleased(modeKey)
            try writeMode(MachineProfile.Fan.manualMode, key: modeKey)
        } catch {
            releaseTestIfIdle()
            throw error
        }
    }

    private func waitUntilReleased(_ modeKey: String) throws {
        for _ in 0..<MachineProfile.Fan.unlockPolls {
            if try readUInt8(modeKey) != MachineProfile.Fan.systemMode { return }
            Thread.sleep(forTimeInterval: MachineProfile.Fan.unlockPollSeconds)
        }
        throw SMCError.message("The thermal manager did not release the fan")
    }

    /// `Ftst` is global. Clearing it while another fan is still manual hands that fan back.
    private func releaseTestIfIdle() {
        guard keyExists(MachineProfile.Fan.testKey) else { return }
        let count = (try? fanCount()) ?? 0
        for fan in 0..<count {
            guard let modeKey = modeKey(for: fan) else { continue }
            if (try? readUInt8(modeKey)) == MachineProfile.Fan.manualMode { return }
        }
        try? write(MachineProfile.Fan.testKey, bytes: [MachineProfile.Fan.testReleased])
    }

    private func keyExists(_ name: String) -> Bool {
        guard let output = try? call(key: name, command: commandKeyInfo, payload: []) else { return false }
        return output[MachineProfile.SMCLayout.resultOffset] == 0
    }

    private func readUInt8(_ name: String) throws -> UInt8 {
        let data = try read(name)
        guard let byte = data.first else { throw SMCError.message("Empty key \(name)") }
        return byte
    }

    private func readNumber(_ name: String) throws -> Double {
        let info = try call(key: name, command: commandKeyInfo, payload: [])
        guard info[MachineProfile.SMCLayout.resultOffset] == 0 else { throw SMCError.message("Missing key \(name)") }
        let type = fourCC(info, offset: MachineProfile.SMCLayout.typeOffset)
        let data = try read(name)
        if type == MachineProfile.SMCLayout.floatType, data.count == 4 {
            let value = data.withUnsafeBytes { $0.load(as: Float.self) }
            return Double(value)
        }
        if type == MachineProfile.SMCLayout.fixedPointType, data.count >= 2 {
            let raw = UInt16(data[0]) << 8 | UInt16(data[1])
            return Double(raw) / 4
        }
        if data.count == 1 { return Double(data[0]) }
        throw SMCError.message("Unknown format for \(name)")
    }

    private func read(_ name: String) throws -> Data {
        let info = try call(key: name, command: commandKeyInfo, payload: [])
        guard info[MachineProfile.SMCLayout.resultOffset] == 0 else { throw SMCError.message("Missing key \(name)") }
        let dataSize = info.withUnsafeBytes { $0.load(fromByteOffset: MachineProfile.SMCLayout.dataSizeOffset, as: UInt32.self) }
        let output = try call(key: name, command: commandRead, dataSize: dataSize, payload: [])
        guard output[MachineProfile.SMCLayout.resultOffset] == 0 else { throw SMCError.message("Cannot read \(name)") }
        let start = MachineProfile.SMCLayout.dataOffset
        return output.subdata(in: start..<(start + Int(dataSize)))
    }

    private func write(_ name: String, bytes: [UInt8]) throws {
        let info = try call(key: name, command: commandKeyInfo, payload: [])
        guard info[MachineProfile.SMCLayout.resultOffset] == 0 else { throw SMCError.message("Missing key \(name)") }
        let declared = info.withUnsafeBytes { $0.load(fromByteOffset: MachineProfile.SMCLayout.dataSizeOffset, as: UInt32.self) }
        guard Int(declared) == bytes.count else {
            throw SMCError.message("Key size mismatch for \(name)")
        }
        let output = try call(
            key: name,
            command: commandWrite,
            dataSize: declared,
            dataType: info.subdata(in: MachineProfile.SMCLayout.typeOffset..<(MachineProfile.SMCLayout.typeOffset + 4)),
            payload: bytes
        )
        guard output[MachineProfile.SMCLayout.resultOffset] == 0 else {
            throw SMCError.message("Write to \(name) was rejected (0x\(String(output[MachineProfile.SMCLayout.resultOffset], radix: 16)))")
        }
    }

    private func call(
        key: String,
        command: UInt8,
        dataSize: UInt32 = 0,
        dataType: Data = Data(),
        payload: [UInt8]
    ) throws -> Data {
        if connection == 0 {
            if let error = open() { throw SMCError.message(error) }
        }
        var input = Data(count: size)
        var encoded: UInt32 = 0
        for byte in key.utf8.prefix(4) {
            encoded = (encoded << 8) | UInt32(byte)
        }
        input.withUnsafeMutableBytes { raw in
            raw.storeBytes(of: encoded, toByteOffset: MachineProfile.SMCLayout.keyOffset, as: UInt32.self)
            raw.storeBytes(of: dataSize, toByteOffset: MachineProfile.SMCLayout.dataSizeOffset, as: UInt32.self)
        }
        input[MachineProfile.SMCLayout.commandOffset] = command
        if dataType.count == 4 {
            let type = MachineProfile.SMCLayout.typeOffset
            input.replaceSubrange(type..<(type + 4), with: dataType)
        }
        if !payload.isEmpty {
            let data = MachineProfile.SMCLayout.dataOffset
            input.replaceSubrange(data..<(data + payload.count), with: payload)
        }
        var output = Data(count: size)
        var outputSize = size
        let result: kern_return_t = input.withUnsafeMutableBytes { inputRaw in
            output.withUnsafeMutableBytes { outputRaw in
                IOConnectCallStructMethod(
                    connection,
                    MachineProfile.SMCLayout.method,
                    inputRaw.baseAddress,
                    size,
                    outputRaw.baseAddress,
                    &outputSize
                )
            }
        }
        guard result == KERN_SUCCESS else {
            throw SMCError.message("SMC returned error \(result)")
        }
        return output
    }

    private func fourCC(_ data: Data, offset: Int) -> String {
        let value = data.withUnsafeBytes { $0.load(fromByteOffset: offset, as: UInt32.self) }
        let chars = [
            UInt8((value >> 24) & 0xff),
            UInt8((value >> 16) & 0xff),
            UInt8((value >> 8) & 0xff),
            UInt8(value & 0xff),
        ]
        return String(bytes: chars, encoding: .ascii)?
            .trimmingCharacters(in: .whitespaces) ?? ""
    }
}

enum SMCError: Error {
    case message(String)
}
