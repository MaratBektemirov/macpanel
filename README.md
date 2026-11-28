# MacPanel

A minimalist menu-bar app for Apple silicon: core temperatures, and fan speed on a tachometer drawn like a BMW dial.

![MacPanel](https://raw.githubusercontent.com/MaratBektemirov/macpanel/master/screen.png)

## Build

Needs **macOS 14 or later** on Apple silicon, and **Xcode 16 or later** (Swift 6). The package declares `swift-tools-version: 6.0`. No Homebrew packages and no extra libraries. This tree was built with Xcode 26.6 and Swift 6.3.3.

Install Xcode from the App Store, then point the tools at it once:

```bash
sudo xcode-select -s /Applications/Xcode.app
sudo xcodebuild -license accept
```

Command Line Tools are enough when they include Swift 6 (`xcode-select --install`). A full Xcode install is the reliable way to get that compiler.

After that, from the repository root, the build is one command:

```bash
make
open dist/MacPanel.app
```

`make` builds a release binary and writes `dist/MacPanel.app`. The privileged helper is inside that bundle. There is no Developer ID signature: the build signs the app ad-hoc, so it opens on the Mac that compiled it. A copy downloaded from the internet is opened with Control-click → Open.

Released under the [MIT License](LICENSE). The software is provided as is, without warranty. The author accepts no liability for its use.

## Fan helper

Temperatures are read by the app. Changing the fan speed installs a helper that runs as root. macOS asks for an administrator password once. The helper is the LaunchDaemon `com.macpanel.fanhelper`. It starts at boot and stays running. Its socket is `/var/run/macpanel-fan.sock`, group `staff`. Any program running as a user in that group can set the fan speed.

Open MacPanel and choose **Install Helper**.

Quit MacPanel before removing the helper. On quit it returns the fans to automatic. Then:

```bash
sudo launchctl bootout system/com.macpanel.fanhelper
sudo rm -f /Library/LaunchDaemons/com.macpanel.fanhelper.plist
sudo rm -f /Library/PrivilegedHelperTools/com.macpanel.fanhelper
sudo rm -f /var/run/macpanel-fan.sock
sudo rm -rf /Library/Logs/MacPanel
```

## macOS

Build and run on **macOS 14 or later**, **Apple silicon** only (arm64).

Checked on **macOS 26.3.1**, 14-inch MacBook Pro, **Apple M5**, model `Mac17,2`.

Key names depend on the chip and the OS. On macOS 26 the fan mode key is often `F0md`. On earlier systems it is `F0Md`. The app tries both.

## Processors

Aimed at **M1, M2, M3, M4, and M5**, including Pro, Max, and Ultra. There is no model list. Each machine is read from the keys it actually has.

| Generation | How manual mode is taken | Checked here |
| --- | --- | --- |
| M1 | Usually a direct mode write. `Ftst` may exist and is often unused. | No |
| M2 | Same path as M1. | No |
| M3, M4 | If the direct write is rejected and `Ftst` exists: set `Ftst` to 1, wait until mode leaves 3, then set manual mode and the target speed. | No |
| M5 | Direct write. No `Ftst` key. Mode key `F0md`. | Yes, this MacBook Pro |
| macOS 26 on an earlier chip | Some machines (including M3 Ultra) already use `F0md` and have no `Ftst`. Those take the direct write. | No |

Mode 0 is automatic. Mode 1 is manual. Mode 3 means the thermal manager is holding the fan.

A **MacBook Air** or any other fanless Mac reports `FNum` = 0. Temperatures stay. The speed control is hidden.

Fans are read as `F0`, `F1`, and so on, for as many as `FNum` reports. The checked MacBook Pro has one fan.

The `Ftst` path is in the helper shipped inside the app. An already installed helper picks it up after it is installed again. This M5 does not need that reinstall.

## Temperatures

Die sensors, several points per cluster:

- `Tp` — performance, also the CPU figure in the menu bar
- `Te` — efficiency
- `Tg` — GPU

Performance and efficiency titles come from the system (`hw.perflevel0`, `hw.perflevel1`).

## Throttle limits

Apple does not publish a throttle temperature for these chips. The panel reads the firmware properties below from `ApplePMPv2` (and deeper in the IORegistry if that node lacks the name). A missing value is left blank. Pro, Max, and Ultra use the same property names. The number is whatever that Mac’s firmware stores, so two machines in one generation can differ.

| Chip | Performance | Efficiency | GPU | Source |
| --- | --- | --- | --- | --- |
| M1 | live `lts-ctrl-pcore-dtt_min` | live `die0-fast-die-loop-eacc-hs-target` | live `lts-ctrl-gpu-dtt_min` | Not measured here. No Apple spec for this field. |
| M2 | same properties | same | same | Not measured here. |
| M3 | same properties | same, plus `die1-…` on a dual-die Ultra | same | Not measured here. |
| M4 | same properties | same | same | Not measured here. |
| M5, this 14-inch MacBook Pro (`Mac17,2`) | 102° start, 110° hotspot | 110° hotspot target | 105° start, 110° top of the band | `ioreg -r -n ApplePMPv2` on this Mac, macOS 26.3.1 |

On this M5 the bytes are little-endian. `lts-ctrl-pcore-dtt_min` is `<66000000>` (102). `lts-ctrl-gpu-dtt_min` is `<69000000>` (105). Both `dtt_max` values and the performance hotspot `die0-fast-die-loop-pacc-hs-target` are 110. The efficiency hotspot `die0-fast-die-loop-eacc-hs-target` is `<00006e00>`, 16.16 fixed point, also 110. The panel shows the start for performance and GPU, and the hotspot target for efficiency.

Help is needed to collect these readings on other M-series Macs and to adapt the app to them. Useful reports are the chip name, `hw.model`, the macOS version, and the output of `ioreg -r -n ApplePMPv2` for `lts-ctrl-pcore-dtt_min`, `lts-ctrl-gpu-dtt_min`, and `die0-fast-die-loop-eacc-hs-target`. The same goes for fan behavior that differs from this M5: the mode key (`F0md` or `F0Md`) and whether `Ftst` is present.

## Noise estimate

The `~dB` figure under the tachometer is an estimate. For a blower in the class of this 14-inch Pro (about 2300–6500 RPM) the floor is about 25 dB, and Comfort is 3500 RPM. On a fan with a different speed range, Comfort is the +10 dB step above that fan’s own minimum, using the same curve.
