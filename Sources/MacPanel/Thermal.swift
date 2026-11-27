import Darwin
import Foundation
import IOKit
import PanelProtocol

struct CoreTemperature: Identifiable, Equatable {
    var id: String
    var group: String
    var celsius: Double
    /// Cluster throttle start. Performance and GPU use different limits.
    var limit: Double?
    /// Performance cores supply the headline CPU temperature.
    var throttles: Bool
}

/// Per-core temperatures and the point where performance-core throttling starts.
final class ThermalReader {
    private struct Sensor {
        var key: UInt32
        var group: String
        var limit: Double?
        var throttles: Bool
    }

    private var connection: io_connect_t = 0
    private var sensors: [Sensor] = []
    private(set) var ready = false
    private(set) var cpu: Double?
    private(set) var throttle: Double?
    private(set) var cores: [CoreTemperature] = []

    func load() {
        DispatchQueue.global(qos: .userInitiated).async {
            let limits = Self.limits()
            let sensors = Self.coreSensors(
                cpuLimit: limits.cpu,
                efficiencyLimit: limits.efficiency,
                gpuLimit: limits.gpu
            )
            DispatchQueue.main.async {
                self.sensors = sensors
                self.throttle = limits.cpu
                self.connection = Self.openConnection()
                self.ready = true
                self.poll()
                FanModel.shared.refresh()
            }
        }
    }

    func poll() {
        guard ready else { return }
        if connection == 0 {
            connection = Self.openConnection()
        }
        cores = sensors.enumerated().compactMap { offset, sensor in
            guard let value = readFloat(sensor.key),
                  (MachineProfile.Sensors.minimumCelsius...MachineProfile.Sensors.maximumCelsius).contains(value) else { return nil }
            return CoreTemperature(
                id: "\(sensor.group)#\(offset)",
                group: sensor.group,
                celsius: value,
                limit: sensor.limit,
                throttles: sensor.throttles
            )
        }
        cpu = cores.filter(\.throttles).map(\.celsius).max() ?? cores.map(\.celsius).max()
    }

    private func readFloat(_ key: UInt32) -> Double? {
        let layout = MachineProfile.SMCLayout.self
        guard let info = Self.call(connection, key: key, command: layout.commandKeyInfo),
              info[layout.resultOffset] == 0 else { return nil }
        let dataSize = info.withUnsafeBytes { $0.load(fromByteOffset: layout.dataSizeOffset, as: UInt32.self) }
        guard dataSize == 4,
              let output = Self.call(connection, key: key, command: layout.commandRead, dataSize: dataSize),
              output[layout.resultOffset] == 0 else { return nil }
        let start = layout.dataOffset
        return Double(output.subdata(in: start..<(start + 4)).withUnsafeBytes { $0.load(as: Float.self) })
    }

    private static func coreSensors(cpuLimit: Double?, efficiencyLimit: Double?, gpuLimit: Double?) -> [Sensor] {
        let performance = sysctlString(MachineProfile.Sensors.performanceNameKey)
            ?? MachineProfile.Sensors.performanceFallback
        let efficiency = sysctlString(MachineProfile.Sensors.efficiencyNameKey)
            ?? MachineProfile.Sensors.efficiencyFallback
        let connection = openConnection()
        guard connection != 0 else { return [] }
        defer { IOServiceClose(connection) }
        let layout = MachineProfile.SMCLayout.self
        guard let countData = call(connection, key: keyCode(layout.keyCount), command: layout.commandRead, dataSize: 4),
              countData[layout.resultOffset] == 0 else { return [] }
        let raw = countData.subdata(in: layout.dataOffset..<(layout.dataOffset + 4))
        let count = UInt32(raw[0]) << 24 | UInt32(raw[1]) << 16 | UInt32(raw[2]) << 8 | UInt32(raw[3])
        var performanceKeys: [UInt32] = []
        var efficiencyKeys: [UInt32] = []
        var gpuKeys: [UInt32] = []
        for index: UInt32 in 0..<min(count, 4000) {
            guard let entry = call(connection, command: layout.commandIndex, data32: index),
                  entry[layout.resultOffset] == 0 else { continue }
            let key = entry.withUnsafeBytes { $0.load(as: UInt32.self) }
            let name = fourCC(key)
            guard let info = call(connection, key: key, command: layout.commandKeyInfo),
                  info[layout.resultOffset] == 0 else { continue }
            let type = fourCC(info.withUnsafeBytes { $0.load(fromByteOffset: layout.typeOffset, as: UInt32.self) })
            guard type.trimmingCharacters(in: .whitespaces) == layout.floatType else { continue }
            if name.hasPrefix(MachineProfile.Sensors.performancePrefix) {
                performanceKeys.append(key)
            } else if name.hasPrefix(MachineProfile.Sensors.efficiencyPrefix) {
                efficiencyKeys.append(key)
            } else if name.hasPrefix(MachineProfile.Sensors.gpuPrefix) {
                gpuKeys.append(key)
            }
        }
        func numbered(_ keys: [UInt32], title: String, limit: Double?, throttles: Bool) -> [Sensor] {
            keys.sorted { fourCC($0) < fourCC($1) }.map { key in
                Sensor(key: key, group: title, limit: limit, throttles: throttles)
            }
        }
        return numbered(performanceKeys, title: performance, limit: cpuLimit, throttles: true)
            + numbered(efficiencyKeys, title: efficiency, limit: efficiencyLimit, throttles: false)
            + numbered(gpuKeys, title: MachineProfile.Sensors.gpuTitle, limit: gpuLimit, throttles: false)
    }

    private static func sysctlString(_ name: String) -> String? {
        var size = 0
        guard sysctlbyname(name, nil, &size, nil, 0) == 0, size > 1 else { return nil }
        var buffer = [CChar](repeating: 0, count: size)
        guard sysctlbyname(name, &buffer, &size, nil, 0) == 0 else { return nil }
        let value = String(cString: buffer).trimmingCharacters(in: .whitespacesAndNewlines)
        return value.isEmpty ? nil : value
    }

    /// Performance and GPU publish `dtt_min`. Efficiency publishes a hotspot target instead.
    /// The names live on ApplePMPv2 on current systems. Older chips keep the same
    /// names deeper in the registry, so a missing name triggers a scan.
    private static func limits() -> (cpu: Double?, efficiency: Double?, gpu: Double?) {
        let values = throttleValues()
        return (
            firstCelsius(values, MachineProfile.Throttle.performanceKeys),
            firstCelsius(values, MachineProfile.Throttle.efficiencyKeys),
            firstCelsius(values, MachineProfile.Throttle.gpuKeys)
        )
    }

    private static func firstCelsius(_ values: [String: Any], _ keys: [String]) -> Double? {
        for key in keys {
            if let value = celsius(values[key]) { return value }
        }
        return nil
    }

    private static func throttleValues() -> [String: Any] {
        let groups = [
            MachineProfile.Throttle.performanceKeys,
            MachineProfile.Throttle.efficiencyKeys,
            MachineProfile.Throttle.gpuKeys,
        ]
        var found: [String: Any] = [:]
        for name in MachineProfile.Throttle.services {
            let service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching(name))
            guard service != 0 else { continue }
            absorb(service, wanted: Set(groups.joined()), into: &found)
            IOObjectRelease(service)
        }
        let missing = groups.filter { group in group.allSatisfy { found[$0] == nil } }
        if !missing.isEmpty {
            let root = IORegistryGetRootEntry(kIOMainPortDefault)
            if root != 0 {
                scan(root, wanted: Set(missing.joined()), found: &found, depth: 0)
                IOObjectRelease(root)
            }
        }
        return found
    }

    private static func absorb(_ entry: io_registry_entry_t, wanted: Set<String>, into found: inout [String: Any]) {
        var properties: Unmanaged<CFMutableDictionary>?
        guard IORegistryEntryCreateCFProperties(entry, &properties, kCFAllocatorDefault, 0) == KERN_SUCCESS,
              let dictionary = properties?.takeRetainedValue() as? [String: Any] else { return }
        for key in wanted where found[key] == nil {
            if let value = dictionary[key] { found[key] = value }
        }
    }

    private static func scan(_ entry: io_registry_entry_t, wanted: Set<String>, found: inout [String: Any], depth: Int) {
        guard depth < 24, wanted.contains(where: { found[$0] == nil }) else { return }
        absorb(entry, wanted: wanted, into: &found)
        var iterator: io_iterator_t = 0
        guard IORegistryEntryGetChildIterator(entry, kIOServicePlane, &iterator) == KERN_SUCCESS else { return }
        defer { IOObjectRelease(iterator) }
        while wanted.contains(where: { found[$0] == nil }) {
            let child = IOIteratorNext(iterator)
            if child == 0 { break }
            scan(child, wanted: wanted, found: &found, depth: depth + 1)
            IOObjectRelease(child)
        }
    }

    private static func celsius(_ value: Any?) -> Double? {
        guard let data = value as? Data, data.count == 4 else { return nil }
        let raw = data.withUnsafeBytes { $0.load(as: Int32.self) }
        let band = Double(MachineProfile.Throttle.readingMinimum)...Double(MachineProfile.Throttle.readingMaximum)
        if band.contains(Double(raw)) { return Double(raw) }
        let scaled = Double(raw) / 65536
        if band.contains(scaled) { return scaled }
        return nil
    }

    private static func openConnection() -> io_connect_t {
        let service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching(MachineProfile.SMCLayout.service))
        guard service != 0 else { return 0 }
        var connection: io_connect_t = 0
        let result = IOServiceOpen(service, mach_task_self_, 0, &connection)
        IOObjectRelease(service)
        return result == KERN_SUCCESS ? connection : 0
    }

    private static func call(
        _ connection: io_connect_t,
        key: UInt32? = nil,
        command: UInt8,
        dataSize: UInt32 = 0,
        data32: UInt32 = 0
    ) -> Data? {
        guard connection != 0 else { return nil }
        let layout = MachineProfile.SMCLayout.self
        var input = Data(count: layout.structSize)
        input.withUnsafeMutableBytes { raw in
            if let key { raw.storeBytes(of: key, toByteOffset: layout.keyOffset, as: UInt32.self) }
            raw.storeBytes(of: dataSize, toByteOffset: layout.dataSizeOffset, as: UInt32.self)
            raw.storeBytes(of: data32, toByteOffset: layout.data32Offset, as: UInt32.self)
        }
        input[layout.commandOffset] = command
        var output = Data(count: layout.structSize)
        var outputSize = layout.structSize
        let result: kern_return_t = input.withUnsafeMutableBytes { inputRaw in
            output.withUnsafeMutableBytes { outputRaw in
                IOConnectCallStructMethod(
                    connection,
                    layout.method,
                    inputRaw.baseAddress,
                    layout.structSize,
                    outputRaw.baseAddress,
                    &outputSize
                )
            }
        }
        guard result == KERN_SUCCESS else { return nil }
        return output
    }

    private static func keyCode(_ name: String) -> UInt32 {
        var key: UInt32 = 0
        for byte in name.utf8.prefix(4) { key = (key << 8) | UInt32(byte) }
        return key
    }

    private static func fourCC(_ value: UInt32) -> String {
        let bytes = [
            UInt8((value >> 24) & 0xff),
            UInt8((value >> 16) & 0xff),
            UInt8((value >> 8) & 0xff),
            UInt8(value & 0xff),
        ]
        return String(bytes: bytes, encoding: .ascii) ?? ""
    }
}
