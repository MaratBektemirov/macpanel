import AppKit
import Foundation
import PanelProtocol
import SwiftUI

@MainActor
@Observable
final class FanModel {
    static let shared = FanModel()

    var fans: [FanStatus] = []
    var connected = false
    var needsInstall = true
    var versionMismatch = false
    var errorText: String?
    var installing = false
    var badge = "—"
    var draggingFan: Int?
    /// Fan waiting until its real speed reaches the slider value.
    var settlingFan: Int?
    var settlingTarget: Double?
    private var settlingSince: Date?
    var cpuTemperature: Double?
    var throttleTemperature: Double?
    var cores: [CoreTemperature] = []

    private let thermal = ThermalReader()
    private var timer: Timer?

    private init() {
        thermal.load()
        refresh()
        timer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { _ in
            DispatchQueue.main.async {
                FanModel.shared.refresh()
            }
        }
    }

    func refresh() {
        thermal.poll()
        cpuTemperature = thermal.cpu
        throttleTemperature = thermal.throttle
        cores = thermal.cores
        guard draggingFan == nil else {
            updateBadge()
            return
        }
        let response = HelperClient.send(HelperRequest(op: "ping"))
        if !response.ok {
            connected = false
            needsInstall = true
            versionMismatch = false
            updateBadge()
            return
        }
        connected = true
        needsInstall = false
        versionMismatch = response.version != helperProtocolVersion
        let status = HelperClient.send(HelperRequest(op: "status"))
        if status.ok, let fans = status.fans {
            self.fans = fans
            errorText = nil
        } else {
            errorText = status.error
        }
        updateBadge()
        checkArrival()
    }

    /// Holds the slider until the fan's actual speed is near `rpm`.
    func settle(id: Int, rpm: Double) {
        settlingFan = id
        settlingTarget = rpm
        settlingSince = Date()
        let response = HelperClient.send(HelperRequest(op: "manual", id: id, rpm: rpm))
        apply(response)
        if !response.ok {
            clearSettle()
        }
    }

    func setAuto(id: Int?) {
        clearSettle()
        draggingFan = nil
        let response = HelperClient.send(HelperRequest(op: "auto", id: id))
        apply(response)
    }

    func install() {
        guard !installing else { return }
        installing = true
        errorText = nil
        NSApp.activate()
        let executable = Bundle.main.bundleURL
            .appendingPathComponent("Contents/MacOS/macpanel-fanhelper").path
        DispatchQueue.global(qos: .userInitiated).async {
            let result = HelperInstaller.install(helperPath: executable)
            DispatchQueue.main.async {
                FanModel.shared.installing = false
                if let result {
                    FanModel.shared.errorText = result
                }
                FanModel.shared.refresh()
            }
        }
    }

    func quit() {
        _ = HelperClient.send(HelperRequest(op: "auto"))
        NSApp.terminate(nil)
    }

    private func apply(_ response: HelperResponse) {
        if response.ok, let fans = response.fans {
            self.fans = fans
            errorText = nil
            updateBadge()
            checkArrival()
        } else {
            errorText = response.error ?? "Command failed"
            refresh()
        }
    }

    private func checkArrival() {
        guard let id = settlingFan, let target = settlingTarget else { return }
        if let settlingSince, Date().timeIntervalSince(settlingSince) > 12 {
            clearSettle()
            return
        }
        guard let fan = fans.first(where: { $0.id == id }) else { return }
        if abs(fan.rpm - target) <= 60 {
            clearSettle()
        }
    }

    private func clearSettle() {
        settlingFan = nil
        settlingTarget = nil
        settlingSince = nil
    }

    private func updateBadge() {
        var parts: [String] = []
        if connected, let rpm = fans.map(\.rpm).max() {
            parts.append("\(Int(rpm.rounded()))")
        }
        if let cpu = cpuTemperature {
            if let throttle = throttleTemperature {
                parts.append("\(Int(cpu.rounded()))/\(Int(throttle.rounded()))°")
            } else {
                parts.append("\(Int(cpu.rounded()))°")
            }
        }
        badge = parts.isEmpty ? "—" : parts.joined(separator: " ")
    }
}
