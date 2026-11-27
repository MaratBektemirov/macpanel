import Foundation

/// Hardware and OS differences for Apple silicon.
///
/// Names are probed at runtime. This file is the list of what to probe, and
/// in which order, because the keys change by chip and by macOS.
///
/// Fan mode is `F0md` or `F0Md`. Mode 0 is automatic, 1 is manual, 3 means the
/// thermal manager is holding the fan. The manual write is tried first: M1,
/// M5, and macOS 26 machines without `Ftst` accept it. When that write is
/// rejected and `Ftst` exists (typical M3/M4 while mode stays 3), the helper
/// sets `Ftst` to 1, waits until mode leaves 3, then writes manual and the
/// target. `Ftst` is cleared only after every fan is automatic again.
/// Fanless Airs report `FNum` = 0. Core sensors stay `Tp` / `Te` / `Tg`.
public enum MachineProfile {
    public enum Fan {
        public static let countKey = "FNum"
        public static let autoMode: UInt8 = 0
        public static let manualMode: UInt8 = 1
        public static let systemMode: UInt8 = 3
        /// thermalmonitord drops mode 3 about 3–6 s after `Ftst` = 1.
        public static let unlockPolls = 100
        public static let unlockPollSeconds = 0.1
        public static let manualCommandTimeout = 15

        public static func actualKey(_ fan: Int) -> String { "F\(fan)Ac" }
        public static func minimumKey(_ fan: Int) -> String { "F\(fan)Mn" }
        public static func maximumKey(_ fan: Int) -> String { "F\(fan)Mx" }
        public static func targetKey(_ fan: Int) -> String { "F\(fan)Tg" }

        /// Lowercase on macOS 26 (this M5, and some earlier chips on the same OS).
        /// Uppercase on earlier systems, including M4.
        public static func modeKeyCandidates(_ fan: Int) -> [String] {
            ["F\(fan)md", "F\(fan)Md"]
        }

        /// Absent on M5 and on some macOS 26 machines. A missing key means skip it.
        public static let testKey = "Ftst"
        public static let testEngaged: UInt8 = 1
        public static let testReleased: UInt8 = 0
    }

    public enum Sensors {
        public static let performancePrefix = "Tp"
        public static let efficiencyPrefix = "Te"
        public static let gpuPrefix = "Tg"
        public static let performanceNameKey = "hw.perflevel0.name"
        public static let efficiencyNameKey = "hw.perflevel1.name"
        public static let performanceFallback = "Performance"
        public static let efficiencyFallback = "Efficiency"
        public static let gpuTitle = "GPU"
        /// Die sensors outside this band are ignored.
        public static let minimumCelsius = 15.0
        public static let maximumCelsius = 140.0
    }

    /// AppleSMC user-client layout. Same struct on the M-series Macs this talks to.
    /// Speeds and temperatures are `flt`. `fpe2` is the older fixed-point speed (value / 4).
    public enum SMCLayout {
        public static let service = "AppleSMC"
        public static let structSize = 80
        public static let method: UInt32 = 2
        public static let commandRead: UInt8 = 5
        public static let commandWrite: UInt8 = 6
        public static let commandIndex: UInt8 = 8
        public static let commandKeyInfo: UInt8 = 9
        public static let keyOffset = 0
        public static let dataSizeOffset = 28
        public static let typeOffset = 32
        public static let resultOffset = 40
        public static let commandOffset = 42
        public static let data32Offset = 44
        public static let dataOffset = 48
        public static let floatType = "flt"
        public static let fixedPointType = "fpe2"
        public static let keyCount = "#KEY"
    }

    public enum Throttle {
        /// Newest power-manager node. Older chips keep the same property names
        /// deeper in the IORegistry, so the reader scans if this node lacks them.
        public static let services = ["ApplePMPv2"]

        /// Where the performance-core throttle band starts. Integer degrees.
        public static let performanceKeys = ["lts-ctrl-pcore-dtt_min"]
        /// Where the GPU throttle band starts. Integer degrees.
        public static let gpuKeys = ["lts-ctrl-gpu-dtt_min"]
        /// Efficiency cores do not publish `dtt_min`. The hotspot target is
        /// 16.16 fixed-point degrees. Ultra-class machines can have a second die.
        public static let efficiencyKeys = [
            "die0-fast-die-loop-eacc-hs-target",
            "die1-fast-die-loop-eacc-hs-target",
        ]

        public static var allKeys: [String] {
            performanceKeys + efficiencyKeys + gpuKeys
        }

        /// Plain integer degrees, or 16.16 fixed point, both in this band.
        public static let readingMinimum = 60
        public static let readingMaximum = 140
    }

    /// Noise estimate. The absolute level is for the 14-inch Pro blower
    /// (about 2300–6500 RPM, ~25 dB at the floor). The slope, 50·log10, is the
    /// fan law and is reused for other Apple silicon fans, anchored at their
    /// own minimum. Comfort on that blower is the round 3500 RPM where the hum
    /// becomes obvious. Elsewhere it is the same +10 dB step above the floor.
    public enum Acoustics {
        public static let referenceRPM = 2300.0
        public static let referenceDecibels = 25.0
        public static let decibelsPerDecade = 50.0
        public static let proComfortRPM = 3500.0

        public static func usesProBlower(minimum: Double, maximum: Double) -> Bool {
            (2000...2800).contains(minimum) && (6000...7500).contains(maximum)
        }

        public static func comfortRPM(minimum: Double, maximum: Double) -> Double {
            let chosen: Double
            if usesProBlower(minimum: minimum, maximum: maximum) {
                chosen = proComfortRPM
            } else {
                chosen = minimum * pow(10, 10 / decibelsPerDecade)
            }
            return min(max(chosen, minimum), maximum)
        }

        public static func label(rpm: Double, minimum: Double, maximum: Double) -> String {
            guard rpm >= 200 else { return "~0 dB" }
            let anchor = usesProBlower(minimum: minimum, maximum: maximum)
                ? referenceRPM
                : max(minimum, 1)
            let level = referenceDecibels + decibelsPerDecade * log10(rpm / anchor)
            return "~\(Int(level.rounded())) dB"
        }
    }
}
