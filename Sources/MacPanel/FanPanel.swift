import AppKit
import PanelProtocol
import SwiftUI

struct FanPanel: View {
    var model: FanModel

    var body: some View {
        panel
            .frame(width: 300)
    }

    private var panel: some View {
        VStack(alignment: .leading, spacing: 14) {
            temperatureRow
            coreList

            Text("Fan")
                .font(.headline)

            if model.needsInstall {
                Text("Setting the fan speed needs an administrator helper. The password is asked once.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                Button {
                    model.install()
                } label: {
                    if model.installing {
                        ProgressView()
                            .controlSize(.small)
                            .frame(maxWidth: .infinity)
                    } else {
                        Text("Install Helper")
                            .frame(maxWidth: .infinity)
                    }
                }
                .disabled(model.installing)
                .buttonStyle(.borderedProminent)
            } else if model.versionMismatch {
                Text("The helper is out of date. Install it again.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                Button("Update Helper") { model.install() }
                    .buttonStyle(.borderedProminent)
            } else if model.fans.isEmpty {
                Text("No fan found on this Mac.")
                    .foregroundStyle(.secondary)
            } else {
                ForEach(model.fans, id: \.id) { fan in
                    FanRow(fan: fan, model: model)
                }
            }

            if let errorText = model.errorText {
                Text(errorText)
                    .font(.caption)
                    .foregroundStyle(.red)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Divider()
            Button("Quit") { model.quit() }
                .buttonStyle(.borderless)
                .foregroundStyle(.secondary)
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder
    private var coreList: some View {
        let titles = model.cores.reduce(into: [String]()) { titles, core in
            if !titles.contains(core.group) { titles.append(core.group) }
        }
        if !titles.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                ForEach(titles, id: \.self) { title in
                    coreLine(title: title, cores: model.cores.filter { $0.group == title })
                        .font(.callout)
                        .monospacedDigit()
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }

    private func coreLine(title: String, cores: [CoreTemperature]) -> Text {
        var line = Text("\(title): ")
            .foregroundStyle(.secondary)
        for (index, core) in cores.enumerated() {
            if index > 0 {
                line = line + Text(" ")
            }
            let hot = core.limit.map { core.celsius >= $0 } ?? false
            line = line + Text("\(Int(core.celsius.rounded()))°")
                .foregroundStyle(hot ? Color.orange : Color.primary)
        }
        return line
    }

    private var summaries: [ClusterSummary] {
        let titles = model.cores.reduce(into: [String]()) { titles, core in
            if !titles.contains(core.group) { titles.append(core.group) }
        }
        return titles.compactMap { title in
            let cores = model.cores.filter { $0.group == title }
            guard let current = cores.map(\.celsius).max() else { return nil }
            let caption = cores.contains(where: \.throttles) ? "cpu max" : "\(title.lowercased()) max"
            return ClusterSummary(
                title: title,
                caption: caption,
                current: current,
                limit: cores.compactMap(\.limit).first
            )
        }
    }

    @ViewBuilder
    private var temperatureRow: some View {
        let rows = summaries
        if !rows.isEmpty {
            VStack(alignment: .leading, spacing: 6) {
                ForEach(rows) { row in
                    let hot = row.limit.map { row.current >= $0 } ?? false
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        Text("\(Int(row.current.rounded()))°")
                            .font(.system(size: 28, weight: .semibold, design: .rounded))
                            .foregroundStyle(hot ? Color.orange : Color.primary)
                            .monospacedDigit()
                        Text(row.caption)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        Spacer(minLength: 8)
                        if let limit = row.limit {
                            Text("\(Int(limit.rounded()))°")
                                .font(.system(size: 28, weight: .semibold, design: .rounded))
                                .foregroundStyle(.secondary)
                                .monospacedDigit()
                            Text("throttle")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                }
            }
        }
    }
}

private struct ClusterSummary: Identifiable {
    var title: String
    var caption: String
    var current: Double
    var limit: Double?
    var id: String { title }
}

private struct BMWTachometer: View, Animatable {
    var rpm: Double
    var limit: Double

    var animatableData: Double {
        get { rpm }
        set { rpm = newValue }
    }

    private var scaleMax: Double {
        let top = max(limit, rpm, 1000)
        return ceil(top / 1000) * 1000
    }

    var body: some View {
        Canvas { context, size in
            let side = min(size.width, size.height)
            let center = CGPoint(x: size.width / 2, y: size.height / 2)
            let radius = side / 2
            let face = CGRect(x: center.x - radius, y: center.y - radius, width: side, height: side)
            let dial = GraphicsContext.Shading.color(Color(white: 0.05))

            context.fill(Path(ellipseIn: face.insetBy(dx: side * 0.015, dy: side * 0.015)), with: dial)
            context.stroke(
                Path(ellipseIn: face.insetBy(dx: side * 0.02, dy: side * 0.02)),
                with: .color(Color(white: 0.42)),
                lineWidth: side * 0.012
            )

            let start = 150.0 * .pi / 180
            let sweep = 240.0 * .pi / 180
            func angle(_ value: Double) -> Double {
                let fraction = min(max(value / scaleMax, 0), 1)
                return start + sweep * fraction
            }
            func point(_ angle: Double, _ distance: Double) -> CGPoint {
                CGPoint(
                    x: center.x + CGFloat(cos(angle) * distance),
                    y: center.y + CGFloat(sin(angle) * distance)
                )
            }

            let steps = Int(scaleMax / 200)
            for step in 0...steps {
                let value = Double(step) * 200
                let major = step.isMultiple(of: 5)
                let mark = angle(value)
                let outer = radius * 0.90
                let inner = radius * (major ? 0.74 : 0.83)
                var tick = Path()
                tick.move(to: point(mark, inner))
                tick.addLine(to: point(mark, outer))
                context.stroke(
                    tick,
                    with: .color(.white),
                    style: StrokeStyle(lineWidth: major ? side * 0.012 : side * 0.006, lineCap: .butt)
                )
            }

            let thousands = Int(scaleMax / 1000)
            for step in 0...thousands {
                let value = Double(step) * 1000
                let mark = angle(value)
                let numeral = Text("\(step)")
                    .font(.system(size: side * 0.075, weight: .bold))
                    .foregroundStyle(.white)
                context.draw(numeral, at: point(mark, radius * 0.60))
            }

            let shown = min(max(rpm, 0), scaleMax)
            let needle = angle(shown)
            var blade = Path()
            blade.move(to: point(needle + .pi, radius * 0.14))
            blade.addLine(to: point(needle, radius * 0.76))
            context.stroke(
                blade,
                with: .color(Color.black.opacity(0.45)),
                style: StrokeStyle(lineWidth: side * 0.016, lineCap: .round)
            )
            context.stroke(
                blade,
                with: .color(.white),
                style: StrokeStyle(lineWidth: side * 0.011, lineCap: .round)
            )

            let hub = radius * 0.055
            let hubRect = CGRect(x: center.x - hub, y: center.y - hub, width: hub * 2, height: hub * 2)
            context.fill(Path(ellipseIn: hubRect), with: .color(Color(white: 0.75)))
            context.fill(
                Path(ellipseIn: hubRect.insetBy(dx: hub * 0.38, dy: hub * 0.38)),
                with: .color(Color(white: 0.08))
            )

            context.draw(
                Text("\(Int(rpm.rounded()))")
                    .font(.system(size: side * 0.07, weight: .semibold, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(.white),
                at: CGPoint(x: center.x, y: center.y + radius * 0.42)
            )
            context.draw(
                Text("r/min")
                    .font(.system(size: side * 0.04, weight: .medium))
                    .foregroundStyle(Color(white: 0.62)),
                at: CGPoint(x: center.x, y: center.y + radius * 0.55)
            )
        }
    }
}

private struct FanRow: View {
    let fan: FanStatus
    var model: FanModel
    @State private var draft: Double

    init(fan: FanStatus, model: FanModel) {
        self.fan = fan
        self.model = model
        _draft = State(initialValue: fan.manual ? fan.target : fan.rpm)
    }

    var body: some View {
        let lower = min(fan.min, fan.max)
        let upper = max(fan.min, fan.max)
        VStack(alignment: .leading, spacing: 8) {
            BMWTachometer(rpm: fan.rpm, limit: upper)
                .frame(width: 210, height: 210)
                .frame(maxWidth: .infinity)
                .animation(.easeOut(duration: 0.45), value: fan.rpm)
            Text(MachineProfile.Acoustics.label(rpm: fan.rpm, minimum: lower, maximum: upper))
                .font(.caption.monospacedDigit())
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity)
            Text(fan.manual ? "Manual" : "Auto")
                .font(.caption.weight(.semibold))
                .padding(.horizontal, 8)
                .padding(.vertical, 3)
                .background(fan.manual ? Color.orange.opacity(0.18) : Color.green.opacity(0.16), in: Capsule())
                .frame(maxWidth: .infinity)
            if upper - lower >= 1 {
                Slider(value: $draft, in: lower...upper, step: 50) { editing in
                    if editing {
                        model.draggingFan = fan.id
                    } else {
                        // Publishing here makes the slider cancel the drag and snap back.
                        let chosen = draft
                        let fanID = fan.id
                        DispatchQueue.main.async {
                            draft = chosen
                            model.draggingFan = nil
                            model.settle(id: fanID, rpm: chosen)
                        }
                    }
                }
                .disabled(model.settlingFan == fan.id)
                HStack {
                    Text("\(Int(lower.rounded()))")
                    Spacer()
                    let shown: Double = {
                        if model.draggingFan == fan.id { return draft }
                        if model.settlingFan == fan.id { return model.settlingTarget ?? draft }
                        return upper
                    }()
                    Text("\(Int(shown.rounded()))")
                }
                .font(.caption)
                .foregroundStyle(.secondary)
                .monospacedDigit()
                FanPresetControl(selection: selectedPreset(lower: lower, upper: upper)) { preset in
                    switch preset {
                    case .min:
                        choose(lower)
                    case .comfort:
                        choose(MachineProfile.Acoustics.comfortRPM(minimum: lower, maximum: upper))
                    case .auto:
                        model.setAuto(id: fan.id)
                    case .max:
                        choose(upper)
                    }
                }
            }
        }
        .onChange(of: fan) { _, updated in
            guard model.draggingFan != updated.id, model.settlingFan != updated.id else { return }
            draft = updated.manual ? updated.target : updated.rpm
        }
    }

    private func choose(_ rpm: Double) {
        draft = rpm
        model.draggingFan = nil
        model.settle(id: fan.id, rpm: rpm)
    }

    private func selectedPreset(lower: Double, upper: Double) -> FanPreset? {
        let target: Double?
        let manual: Bool
        if model.settlingFan == fan.id {
            target = model.settlingTarget
            manual = true
        } else if fan.manual {
            target = fan.target
            manual = true
        } else {
            target = nil
            manual = false
        }
        guard manual, let target else { return .auto }
        let comfort = MachineProfile.Acoustics.comfortRPM(minimum: lower, maximum: upper)
        if abs(target - lower) <= 60 { return .min }
        if abs(target - comfort) <= 60 { return .comfort }
        if abs(target - upper) <= 60 { return .max }
        return nil
    }
}

private enum FanPreset: Int, CaseIterable {
    case min, comfort, auto, max

    var title: String {
        switch self {
        case .min: "Min"
        case .comfort: "Comfort"
        case .auto: "Auto"
        case .max: "Max"
        }
    }
}

private struct FanPresetControl: NSViewRepresentable {
    var selection: FanPreset?
    var onSelect: (FanPreset) -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(onSelect: onSelect)
    }

    func makeNSView(context: Context) -> NSSegmentedControl {
        let control = NSSegmentedControl(
            labels: FanPreset.allCases.map(\.title),
            trackingMode: .selectOne,
            target: context.coordinator,
            action: #selector(Coordinator.changed(_:))
        )
        control.segmentDistribution = .fillEqually
        control.controlSize = .large
        return control
    }

    func updateNSView(_ control: NSSegmentedControl, context: Context) {
        context.coordinator.onSelect = onSelect
        let index = selection?.rawValue ?? -1
        if control.selectedSegment != index {
            control.selectedSegment = index
        }
    }

    final class Coordinator: NSObject {
        var onSelect: (FanPreset) -> Void

        init(onSelect: @escaping (FanPreset) -> Void) {
            self.onSelect = onSelect
        }

        @objc func changed(_ sender: NSSegmentedControl) {
            guard let preset = FanPreset(rawValue: sender.selectedSegment) else { return }
            onSelect(preset)
        }
    }
}

