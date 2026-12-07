import SwiftUI
import UIKit

// MARK: The island

/// While editing, the Dynamic Island grows into the edit pill, just as it does for the pages: the
/// tool (or the setting being adjusted) on the left, with the tool menu under it, and a live readout
/// on the right. Hold the island itself to see the original photo.
struct EditIsland: View {
    @Bindable var session: EditSession
    let safeTop: CGFloat

    @State private var isOpen = false
    @State private var labelWidth: CGFloat = 0
    @State private var readoutWidth: CGFloat = 0

    private static let inset: CGFloat = 15
    private var island: CGSize { IslandSearch.islandSize }

    /// Both sides the same width, so the island stays in the middle.
    private var extensionWidth: CGFloat {
        guard isOpen else { return 0 }
        return max(40, Self.inset + max(labelWidth, readoutWidth) + 4)
    }

    var body: some View {
        HStack(spacing: 0) {
            toolMenu
                .frame(width: extensionWidth, alignment: .leading)
            Color.clear
                .frame(width: island.width)
                .contentShape(Rectangle())
                .gesture(
                    DragGesture(minimumDistance: 0)
                        .onChanged { _ in
                            guard !session.showsOriginal else { return }
                            session.showsOriginal = true
                            UIImpactFeedbackGenerator(style: .soft).impactOccurred()
                        }
                        .onEnded { _ in session.showsOriginal = false }
                )
                .accessibilityLabel("Hold to see the original")
            readout
                .frame(width: extensionWidth, alignment: .trailing)
        }
        .frame(width: island.width + extensionWidth * 2, height: island.height + 2)
        .background(.black, in: Capsule())
        .clipShape(Capsule())
        .foregroundStyle(.white)
        .animation(.spring(duration: 0.45, bounce: 0.25), value: extensionWidth)
        .padding(.top, IslandSearch.islandTop(safeTop: safeTop) - 1)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .ignoresSafeArea()
        .onAppear {
            withAnimation(.spring(duration: 0.5, bounce: 0.3).delay(0.08)) { isOpen = true }
        }
    }

    private var name: String {
        session.showsOriginal ? "Original" : session.tool.title
    }

    private var toolMenu: some View {
        Menu {
            Picker("Tool", selection: Binding(
                get: { session.tool },
                set: { tool in withAnimation(.spring(duration: 0.4, bounce: 0.15)) { session.tool = tool } }
            )) {
                ForEach(EditTool.allCases) { tool in
                    Label(tool.title, systemImage: tool.symbol).tag(tool)
                }
            }
            .pickerStyle(.inline)
            if session.hasChanges {
                Button(role: .destructive) {
                    session.revertAll()
                } label: {
                    Label("Revert to Original", systemImage: "arrow.uturn.backward")
                }
            }
        } label: {
            HStack(spacing: 3) {
                Text(name)
                    .font(.avenir(size: 14, weight: .semibold))
                    .foregroundStyle(session.showsOriginal ? EditStyle.accent : .white)
                    .contentTransition(.interpolate)
                    .lineLimit(1)
                Image(systemName: "chevron.down")
                    .font(.system(size: 8, weight: .heavy))
                    .opacity(0.55)
            }
            .fixedSize()
            .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { labelWidth = $0 }
            .padding(.leading, Self.inset)
            .frame(maxHeight: .infinity)
            .frame(width: max(extensionWidth, 1), alignment: .leading)
            .contentShape(Rectangle())
        }
        .menuOrder(.fixed)
        .opacity(isOpen ? 1 : 0)
        .animation(.easeOut(duration: 0.25).delay(isOpen ? 0.15 : 0), value: isOpen)
        .animation(.snappy(duration: 0.25), value: name)
        .accessibilityLabel("\(name), change tool")
    }

    /// What the tool is set to: the setting being adjusted, the filter's strength, the crop shape,
    /// or the pen itself (its shape, colour, size and softness).
    private var readout: some View {
        Group {
            switch session.tool {
            case .adjust:
                HStack(spacing: 5) {
                    Image(systemName: session.adjustSetting.symbol)
                        .font(.system(size: 12, weight: .semibold))
                        .contentTransition(.symbolEffect(.replace))
                    Text(session.adjustSetting.title)
                        .font(.avenir(size: 14, weight: .semibold))
                        .contentTransition(.interpolate)
                }
                .foregroundStyle(EditStyle.accent)
                .animation(.snappy(duration: 0.25), value: session.adjustSetting)
            case .filters:
                if session.state.filter != nil {
                    Text("\(Int((session.state.filterAmount * 100).rounded()))%")
                        .font(.avenir(size: 14, weight: .semibold).monospacedDigit())
                        .foregroundStyle(EditStyle.accent)
                } else {
                    Image(systemName: EditTool.filters.symbol)
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(.white.opacity(0.5))
                }
            case .crop:
                Text(session.cropAspect.title)
                    .font(.avenir(size: 14, weight: .semibold))
                    .foregroundStyle(session.cropAspect == .free ? .white.opacity(0.5) : EditStyle.accent)
            case .annotate:
                if session.isErasing || (session.isSelecting && session.selected == nil) {
                    Image(systemName: session.isErasing ? AnnotatePanel.eraserSymbol : AnnotatePanel.selectSymbol)
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(.white.opacity(0.7))
                        .frame(width: 24, height: 24)
                } else {
                    // The pen as it'll draw, or the selected annotation as it now looks.
                    PenPreview(
                        kind: session.selected?.kind ?? session.drawKind,
                        color: session.drawColor.color,
                        width: session.drawWidth,
                        softness: session.drawSoftness
                    )
                    .frame(width: 24, height: 24)
                    .animation(.spring(duration: 0.3, bounce: 0.3), value: session.drawKind)
                }
            }
        }
        .lineLimit(1)
        .fixedSize()
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { readoutWidth = $0 }
        .padding(.trailing, Self.inset)
        .frame(maxHeight: .infinity)
        .opacity(isOpen && !session.showsOriginal ? 1 : 0)
        .animation(.easeOut(duration: 0.25).delay(isOpen ? 0.15 : 0), value: isOpen)
        .animation(.snappy(duration: 0.2), value: session.showsOriginal)
        .allowsHitTesting(false)
    }
}

// MARK: Cancel and Done

/// Down in the strip beside the home indicator, which is otherwise empty.
struct EditActions: View {
    let session: EditSession
    let onCancel: () -> Void
    let onDone: () -> Void

    var body: some View {
        HStack {
            Button(action: onCancel) {
                Text("Cancel")
                    .font(.avenir(.subheadline, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.75))
                    .padding(.horizontal, 18)
                    .frame(height: 40)
                    .contentShape(Rectangle())
            }
            Spacer()
            Button(action: onDone) {
                HStack(spacing: 6) {
                    if session.isSaving {
                        ProgressView().controlSize(.small).tint(.black)
                    } else {
                        Image(systemName: "checkmark")
                            .font(.system(size: 12, weight: .heavy))
                    }
                    Text("Done")
                        .font(.avenir(.subheadline, weight: .bold))
                }
                .foregroundStyle(session.hasChanges ? .black : .white.opacity(0.35))
                .padding(.horizontal, 16)
                .frame(height: 34)
                .background(session.hasChanges ? EditStyle.accent : .white.opacity(0.1), in: Capsule())
                .shadow(color: session.hasChanges ? EditStyle.accent.opacity(0.5) : .clear, radius: 10)
                .frame(height: 40)
                .contentShape(Rectangle())
            }
            .disabled(!session.hasChanges || session.isSaving)
            .animation(.spring(duration: 0.3, bounce: 0.3), value: session.hasChanges)
        }
        .buttonStyle(IslandPress())
        .padding(.horizontal, 10)
    }
}

// MARK: The dock

/// Along the bottom while editing: the controls for the tool in use.
struct EditPanel: View {
    @Bindable var session: EditSession
    /// How much bigger the photo gets when turned, to fill the same space.
    let rotateScale: () -> CGFloat

    var body: some View {
        ZStack {
            switch session.tool {
            case .adjust: AdjustPanel(session: session).transition(Self.swap)
            case .filters: FiltersPanel(session: session).transition(Self.swap)
            case .crop: CropPanel(session: session, rotateScale: rotateScale).transition(Self.swap)
            case .annotate: AnnotatePanel(session: session).transition(Self.swap)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 14)
        .frame(maxWidth: .infinity)
        .background {
            ZStack {
                BackdropBlur(radius: 4)
                Color.black.opacity(0.55)
            }
            .clipShape(RoundedRectangle(cornerRadius: 32, style: .continuous))
        }
        .overlay {
            RoundedRectangle(cornerRadius: 32, style: .continuous)
                .strokeBorder(
                    LinearGradient(colors: [.white.opacity(0.22), .white.opacity(0.04)], startPoint: .top, endPoint: .bottom),
                    lineWidth: 0.75
                )
        }
        .padding(.horizontal, 10)
        .foregroundStyle(.white)
        .environment(\.colorScheme, .dark)
    }

    private static let swap: AnyTransition = .asymmetric(
        insertion: .opacity.combined(with: .scale(scale: 0.94)).combined(with: .offset(y: 10)),
        removal: .opacity.combined(with: .scale(scale: 0.98))
    )
}

// MARK: Adjust

enum AdjustSetting: CaseIterable, Identifiable {
    case exposure, contrast, saturation, temperature, blurSharpen, highlights, shadows, vignette

    var id: Self { self }

    var title: String {
        switch self {
        case .exposure: "Exposure"
        case .contrast: "Contrast"
        case .saturation: "Saturation"
        case .temperature: "Warmth"
        case .blurSharpen: "Sharpness"
        case .highlights: "Highlights"
        case .shadows: "Shadows"
        case .vignette: "Vignette"
        }
    }

    var symbol: String {
        switch self {
        case .exposure: "plusminus.circle"
        case .contrast: "circle.lefthalf.filled"
        case .saturation: "drop.halffull"
        case .temperature: "thermometer.medium"
        case .blurSharpen: "triangle.lefthalf.filled"
        case .highlights: "sun.max"
        case .shadows: "moon"
        case .vignette: "smallcircle.filled.circle"
        }
    }

    var keyPath: WritableKeyPath<EditState, Double> {
        switch self {
        case .exposure: \.exposure
        case .contrast: \.contrast
        case .saturation: \.saturation
        case .temperature: \.temperature
        case .blurSharpen: \.blurSharpen
        case .highlights: \.highlights
        case .shadows: \.shadows
        case .vignette: \.vignette
        }
    }

    var range: ClosedRange<Double> { self == .vignette ? 0...1 : -1...1 }

    /// −100…100, like Photos.
    static func label(_ value: Double) -> String {
        let scaled = Int((value * 100).rounded())
        return scaled > 0 ? "+\(scaled)" : scaled < 0 ? "\u{2212}\(-scaled)" : "0"
    }
}

/// A row of dials, one per setting, each ringed by how far it's been turned; pick one and the
/// ruler under them moves it. Its name and value are up in the island.
private struct AdjustPanel: View {
    @Bindable var session: EditSession

    var body: some View {
        VStack(spacing: 12) {
            HStack(spacing: 0) {
                ForEach(AdjustSetting.allCases) { setting in
                    AdjustDial(
                        setting: setting,
                        value: session.state[keyPath: setting.keyPath],
                        isSelected: session.adjustSetting == setting
                    ) {
                        withAnimation(.spring(duration: 0.35, bounce: 0.4)) { session.adjustSetting = setting }
                    }
                    .frame(maxWidth: .infinity)
                }
            }
            .padding(.top, 4)
            .sensoryFeedback(.selection, trigger: session.adjustSetting)

            RulerSlider(
                value: $session.state[dynamicMember: session.adjustSetting.keyPath],
                range: session.adjustSetting.range
            )
            .id(session.adjustSetting)
        }
    }
}

private struct AdjustDial: View {
    let setting: AdjustSetting
    let value: Double
    let isSelected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            ZStack {
                Circle()
                    .fill(isSelected ? EditStyle.accent.opacity(0.16) : .white.opacity(0.07))
                Circle()
                    .stroke(.white.opacity(isSelected ? 0.3 : 0.12), lineWidth: 2.5)
                // How far it's turned: clockwise from the top for more, anticlockwise for less.
                Circle()
                    .trim(from: 0, to: abs(value) / setting.range.upperBound)
                    .stroke(EditStyle.accent, style: StrokeStyle(lineWidth: 2.5, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                    .scaleEffect(x: value < 0 ? -1 : 1)
                Image(systemName: setting.symbol)
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(isSelected ? EditStyle.accent : .white.opacity(value != 0 ? 1 : 0.7))
            }
            .frame(width: 38, height: 38)
            .scaleEffect(isSelected ? 1.14 : 1)
            .shadow(color: isSelected ? EditStyle.accent.opacity(0.45) : .clear, radius: 8)
            .frame(height: 46)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(setting.title)
        .accessibilityValue(AdjustSetting.label(value))
    }
}

/// A ruler that slides under a fixed needle, like a lens's focus ring. Drag either way to move it;
/// it catches at zero, ticks under the finger as it passes each quarter, and a double tap puts it back.
struct RulerSlider: View {
    @Binding var value: Double
    let range: ClosedRange<Double>
    /// Where a double tap puts it.
    var rest: Double = 0

    @State private var startValue: Double?

    /// A tick every 1/40 of a full −1…1 swing, this far apart.
    private static let step = 0.05
    private static let tickSpacing: CGFloat = 8

    private var pointsPerUnit: CGFloat { Self.tickSpacing / Self.step }
    /// The value the lit part of the ruler starts from.
    private var origin: Double { min(max(0, range.lowerBound), range.upperBound) }

    var body: some View {
        GeometryReader { proxy in
            let middle = proxy.size.width / 2
            Canvas { context, size in
                let count = Int(((range.upperBound - range.lowerBound) / Self.step).rounded())
                let low = min(origin, value), high = max(origin, value)
                for i in 0...count {
                    let tick = range.lowerBound + Double(i) * Self.step
                    let x = middle + (tick - value) * pointsPerUnit
                    guard x > -2, x < size.width + 2 else { continue }
                    let isOrigin = abs(tick - origin) < Self.step / 2
                    let isMajor = i % 5 == 0
                    let height: CGFloat = isOrigin ? 22 : isMajor ? 15 : 8
                    let lit = value != origin && tick >= low - 1e-9 && tick <= high + 1e-9
                    let color: Color = lit ? EditStyle.accent : .white.opacity(isOrigin ? 0.8 : isMajor ? 0.5 : 0.25)
                    let rect = CGRect(x: x - 0.75, y: size.height / 2 - height / 2, width: 1.5, height: height)
                    context.fill(Path(roundedRect: rect, cornerRadius: 0.75), with: .color(color))
                }
            }
            .mask {
                LinearGradient(
                    stops: [
                        .init(color: .clear, location: 0),
                        .init(color: .black, location: 0.2),
                        .init(color: .black, location: 0.8),
                        .init(color: .clear, location: 1),
                    ],
                    startPoint: .leading, endPoint: .trailing
                )
            }
            .overlay {
                Capsule()
                    .fill(.white)
                    .frame(width: 3, height: 30)
                    .shadow(color: EditStyle.accent.opacity(0.8), radius: 6)
            }
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 1)
                    .onChanged { drag in
                        let start = startValue ?? value
                        startValue = start
                        var next = start - drag.translation.width / pointsPerUnit
                        next = min(max(next, range.lowerBound), range.upperBound)
                        // A little catch at the start.
                        if abs(next - origin) < 0.02, range.lowerBound < origin { next = origin }
                        if floor(next / 0.25) != floor(value / 0.25) || (next == origin) != (value == origin) {
                            UISelectionFeedbackGenerator().selectionChanged()
                        }
                        value = next
                    }
                    .onEnded { _ in startValue = nil }
            )
            .onTapGesture(count: 2) {
                value = rest
                UIImpactFeedbackGenerator(style: .light).impactOccurred()
            }
        }
        .frame(height: 36)
    }
}

/// A slim slider filled from zero, for the pen's size and softness.
struct EditSlider: View {
    @Binding var value: Double
    let range: ClosedRange<Double>

    @State private var startValue: Double?

    var body: some View {
        GeometryReader { proxy in
            let width = proxy.size.width
            let span = range.upperBound - range.lowerBound
            let x = (value - range.lowerBound) / span * width
            ZStack(alignment: .leading) {
                Capsule()
                    .fill(.white.opacity(0.18))
                    .frame(height: 4)
                Capsule()
                    .fill(EditStyle.accent)
                    .frame(width: max(x, 4), height: 4)
                Circle()
                    .fill(.white)
                    .frame(width: 20, height: 20)
                    .shadow(color: .black.opacity(0.35), radius: 3, y: 1)
                    .offset(x: x - 10)
            }
            .frame(maxHeight: .infinity)
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 2)
                    .onChanged { drag in
                        let start = startValue ?? value
                        startValue = start
                        value = min(max(start + drag.translation.width / max(width, 1) * span, range.lowerBound), range.upperBound)
                    }
                    .onEnded { _ in startValue = nil }
            )
        }
        .frame(height: 28)
    }
}

// MARK: Filters

/// A strip of the photo through each filter; the picked one lifts and glows. The ruler sets how strong it is.
private struct FiltersPanel: View {
    @Bindable var session: EditSession

    var body: some View {
        VStack(spacing: 10) {
            ScrollViewReader { scroller in
                ScrollView(.horizontal) {
                    HStack(spacing: 8) {
                        tile(nil, title: "Original", image: session.originalThumb)
                        ForEach(PhotoFilter.allCases) { filter in
                            tile(filter, title: filter.title, image: session.thumbnails[filter]).id(filter)
                        }
                    }
                    // Room for the picked tile's lift and glow, so the strip's edges never cut it off.
                    .padding(.horizontal, 12)
                    .padding(.top, 12)
                    .padding(.bottom, 2)
                }
                .scrollIndicators(.hidden)
                .onAppear {
                    if let filter = session.state.filter { scroller.scrollTo(filter, anchor: .center) }
                }
            }
            .sensoryFeedback(.selection, trigger: session.state.filter)

            RulerSlider(value: $session.state.filterAmount, range: 0...1, rest: 1)
                .opacity(session.state.filter == nil ? 0.25 : 1)
                .disabled(session.state.filter == nil)
        }
    }

    private func tile(_ filter: PhotoFilter?, title: String, image: UIImage?) -> some View {
        let selected = session.state.filter == filter
        return Button {
            withAnimation(.spring(duration: 0.35, bounce: 0.45)) {
                session.state.filter = filter
                if filter != nil, session.state.filterAmount == 0 { session.state.filterAmount = 1 }
            }
        } label: {
            VStack(spacing: 5) {
                ZStack {
                    Color.white.opacity(0.08)
                    if let image {
                        Image(uiImage: image).resizable().scaledToFill()
                    }
                }
                .frame(width: 58, height: 58)
                .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                .overlay {
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .strokeBorder(selected ? EditStyle.accent : .white.opacity(0.1), lineWidth: selected ? 2.5 : 0.5)
                }
                .shadow(color: selected ? EditStyle.accent.opacity(0.5) : .clear, radius: 5)
                .scaleEffect(selected ? 1.08 : 1)
                .offset(y: selected ? -4 : 0)
                Text(title)
                    .font(.avenir(.caption2, weight: selected ? .bold : .medium))
                    .foregroundStyle(selected ? EditStyle.accent : .white.opacity(0.7))
                    .lineLimit(1)
                    .fixedSize()
            }
            .frame(minWidth: 60)
        }
        .buttonStyle(.plain)
    }
}

// MARK: Crop

/// Turn on the left, the shapes (each drawn as its shape) in the middle, reset on the right.
private struct CropPanel: View {
    @Bindable var session: EditSession
    let rotateScale: () -> CGFloat

    private var isUntouched: Bool { session.state.crop == EditState.wholeCrop && session.state.turns == 0 }

    var body: some View {
        HStack(spacing: 10) {
            roundButton("rotate.left", label: "Rotate") {
                session.rotate(scale: rotateScale())
            }
            ScrollView(.horizontal) {
                HStack(spacing: 6) {
                    ForEach(CropAspect.allCases) { aspect in
                        chip(aspect)
                    }
                }
                .padding(.horizontal, 4)
            }
            .scrollIndicators(.hidden)
            .mask {
                LinearGradient(
                    stops: [.init(color: .clear, location: 0), .init(color: .black, location: 0.05),
                            .init(color: .black, location: 0.95), .init(color: .clear, location: 1)],
                    startPoint: .leading, endPoint: .trailing
                )
            }
            roundButton("arrow.counterclockwise", label: "Reset") {
                session.resetCrop()
            }
            .disabled(isUntouched)
            .opacity(isUntouched ? 0.35 : 1)
        }
        .sensoryFeedback(.selection, trigger: session.cropAspect)
    }

    private func roundButton(_ symbol: String, label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 17, weight: .semibold))
                .frame(width: 46, height: 46)
                .background(.white.opacity(0.1), in: Circle())
                .overlay { Circle().strokeBorder(.white.opacity(0.12), lineWidth: 0.5) }
                .contentShape(Circle())
        }
        .buttonStyle(IslandPress())
        .accessibilityLabel(label)
    }

    private func chip(_ aspect: CropAspect) -> some View {
        let selected = session.cropAspect == aspect
        let ratio = aspect.ratio(for: session.turnedSize)
        let box: CGFloat = 20
        let shape = ratio.map { $0 >= 1 ? CGSize(width: box, height: box / $0) : CGSize(width: box * $0, height: box) }
            ?? CGSize(width: box, height: box * 0.8)
        return Button {
            withAnimation(.spring(duration: 0.3, bounce: 0.4)) { session.setAspect(aspect) }
        } label: {
            VStack(spacing: 4) {
                RoundedRectangle(cornerRadius: 3)
                    .stroke(selected ? .black : .white.opacity(0.85),
                            style: StrokeStyle(lineWidth: 1.5, dash: aspect == .free ? [3, 2] : []))
                    .frame(width: shape.width, height: shape.height)
                    .frame(width: box, height: box)
                Text(aspect.title)
                    .font(.avenir(size: 10, weight: .semibold))
                    .foregroundStyle(selected ? .black : .white.opacity(0.75))
                    .fixedSize()
            }
            .frame(width: 54, height: 50)
            .background(selected ? EditStyle.accent : .white.opacity(0.07), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .scaleEffect(selected ? 1.04 : 1)
        }
        .buttonStyle(.plain)
    }
}

// MARK: Annotate

private struct AnnotatePanel: View {
    @Bindable var session: EditSession

    static let selectSymbol = "hand.point.up.left"
    static let eraserSymbol = "eraser"

    var body: some View {
        VStack(spacing: 12) {
            HStack(spacing: 6) {
                HStack(spacing: 0) {
                    toolButton(Self.selectSymbol, label: "Select", isOn: session.isSelecting) {
                        session.isSelecting = true
                    }
                    ForEach(Annotation.Kind.allCases) { kind in
                        toolButton(kind.symbol, label: kind.title, isOn: !session.isSelecting && !session.isErasing && session.drawKind == kind) {
                            session.isSelecting = false
                            session.isErasing = false
                            session.drawKind = kind
                        }
                    }
                    toolButton(Self.eraserSymbol, label: "Eraser", isOn: session.isErasing) {
                        session.isErasing = true
                    }
                }
                .padding(3)
                .background(.white.opacity(0.07), in: Capsule())
                Spacer(minLength: 4)
                iconButton("arrow.uturn.backward", label: "Undo", isEnabled: !session.annotationHistory.isEmpty) {
                    session.undoAnnotations()
                }
                iconButton(session.selected == nil ? "trash" : "xmark.bin", label: session.selected == nil ? "Clear" : "Delete", isEnabled: !session.state.annotations.isEmpty) {
                    session.deleteAnnotations()
                }
            }
            .buttonStyle(.plain)
            .sensoryFeedback(.selection, trigger: session.drawKind)
            .sensoryFeedback(.selection, trigger: session.isSelecting)
            .sensoryFeedback(.selection, trigger: session.isErasing)

            HStack(spacing: 0) {
                ForEach(RGBA.palette, id: \.self) { color in
                    let selected = session.drawColor == color
                    Button {
                        withAnimation(.spring(duration: 0.3, bounce: 0.5)) { session.drawColor = color }
                    } label: {
                        Circle()
                            .fill(color.color)
                            .overlay { Circle().strokeBorder(.white.opacity(selected ? 1 : 0.3), lineWidth: selected ? 2.5 : 0.5) }
                            .frame(width: 24, height: 24)
                            .scaleEffect(selected ? 1.3 : 1)
                            .shadow(color: selected ? color.color.opacity(0.7) : .clear, radius: 6)
                            .frame(maxWidth: .infinity, minHeight: 34)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
                ColorPicker("Colour", selection: Binding(
                    get: { session.drawColor.color },
                    set: { session.drawColor = RGBA(UIColor($0)) }
                ), supportsOpacity: true)
                .labelsHidden()
                .frame(maxWidth: .infinity)
            }
            .sensoryFeedback(.selection, trigger: session.drawColor)

            HStack(spacing: 16) {
                labeledSlider("Size") {
                    Circle()
                        .fill(session.drawColor.color)
                        .frame(width: 4 + session.drawWidth * 300, height: 4 + session.drawWidth * 300)
                } slider: {
                    EditSlider(value: $session.drawWidth, range: 0.003...0.05)
                }
                labeledSlider("Softness") {
                    Circle()
                        .fill(session.drawColor.color)
                        .frame(width: 12, height: 12)
                        .blur(radius: session.drawSoftness * 4)
                } slider: {
                    EditSlider(value: $session.drawSoftness, range: 0...1)
                }
            }
        }
    }

    private func labeledSlider(_ title: String, @ViewBuilder preview: () -> some View, @ViewBuilder slider: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(title.uppercased())
                .font(.avenir(size: 10, weight: .semibold))
                .tracking(1)
                .foregroundStyle(.white.opacity(0.5))
                .padding(.leading, 28)
            HStack(spacing: 8) {
                preview().frame(width: 20, height: 20)
                slider()
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(title)
    }

    private func toolButton(_ symbol: String, label: String, isOn: Bool, action: @escaping () -> Void) -> some View {
        Button {
            withAnimation(.spring(duration: 0.3, bounce: 0.4)) { action() }
        } label: {
            Image(systemName: symbol)
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(isOn ? .black : .white)
                .frame(width: 32, height: 36)
                .background {
                    if isOn {
                        Circle().fill(EditStyle.accent)
                            .frame(width: 34, height: 34)
                            .shadow(color: EditStyle.accent.opacity(0.5), radius: 6)
                    }
                }
        }
        .accessibilityLabel(label)
    }

    private func iconButton(_ symbol: String, label: String, isEnabled: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 15, weight: .semibold))
                .frame(width: 34, height: 34)
                .background(.white.opacity(0.07), in: Circle())
        }
        .accessibilityLabel(label)
        .disabled(!isEnabled)
        .opacity(isEnabled ? 1 : 0.35)
    }
}

/// The pen as it will draw, for the island: its shape (the pen's own squiggle, or the line, arrow,
/// box or oval), in its colour, at its thickness and softness.
private struct PenPreview: View {
    let kind: Annotation.Kind
    let color: Color
    /// As a fraction of the photo's short side, like the annotations themselves.
    let width: Double
    let softness: Double

    var body: some View {
        if kind == .pen {
            Image(systemName: kind.symbol)
                .font(.system(size: 17, weight: weight))
                .foregroundStyle(color)
                .blur(radius: softness * 2.5)
        } else {
            shape
        }
    }

    /// Thicker pens, heavier squiggle.
    private var weight: Font.Weight {
        let weights: [Font.Weight] = [.ultraLight, .thin, .light, .regular, .medium, .semibold, .bold, .heavy, .black]
        let fraction = (width - 0.003) / (0.05 - 0.003)
        return weights[min(max(Int((fraction * Double(weights.count - 1)).rounded()), 0), weights.count - 1)]
    }

    private var shape: some View {
        let line = 1 + width * 110
        return Canvas { context, size in
            let inset = line / 2 + 2
            let box = CGRect(origin: .zero, size: size).insetBy(dx: inset, dy: inset)
            let style = StrokeStyle(lineWidth: line, lineCap: .round, lineJoin: .round)
            var path = Path()
            switch kind {
            case .pen:
                return
            case .line:
                path.move(to: CGPoint(x: box.minX, y: box.maxY))
                path.addLine(to: CGPoint(x: box.maxX, y: box.minY))
            case .arrow:
                let tip = CGPoint(x: box.maxX, y: box.minY)
                let head = max(5, line * 2.2)
                path.move(to: CGPoint(x: box.minX, y: box.maxY))
                path.addLine(to: tip)
                path.move(to: CGPoint(x: tip.x - head, y: tip.y))
                path.addLine(to: tip)
                path.addLine(to: CGPoint(x: tip.x, y: tip.y + head))
            case .rectangle:
                path.addRoundedRect(in: box.insetBy(dx: 0, dy: box.height * 0.12), cornerSize: CGSize(width: 1.5, height: 1.5))
            case .oval:
                path.addEllipse(in: box.insetBy(dx: 0, dy: box.height * 0.12))
            }
            context.stroke(path, with: .color(color), style: style)
        }
        .blur(radius: softness * line * 0.6)
    }
}

#if DEBUG
#Preview("Sliders") {
    @Previewable @State var ruler = 0.2
    @Previewable @State var slider = 0.5
    VStack(spacing: 40) {
        RulerSlider(value: $ruler, range: -1...1)
            .frame(height: 60)
        EditSlider(value: $slider, range: 0...1)
            .frame(height: 30)
    }
    .padding()
    .background(.black)
    .preferredColorScheme(.dark)
}
#endif
