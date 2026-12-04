import SwiftUI

// MARK: - Styles panel (compact, iOS-18 style)
//
// Shown inside the controls panel (above the 5 control buttons) when the
// filters button is tapped. Both generations are standalone features —
// the user picks which one to use; the iPhone model does not gate anything.
// The engine (StylesEngine.swift) is untouched; this is only the UI.

struct StylesPanelView: View {
    @ObservedObject var manager: CameraManager

    var body: some View {
        VStack(spacing: 10) {
            // Mode switch: Classic (gen-1) / Palette (gen-2)
            Picker("Styles", selection: $manager.styleMode) {
                Text("Classic").tag(StyleMode.classic)
                Text("Palette").tag(StyleMode.palette)
            }
            .pickerStyle(.segmented)
            .padding(.horizontal, 16)

            if manager.styleMode == .classic {
                ClassicStylesView(manager: manager)
            } else {
                PaletteStylesView(manager: manager)
            }
        }
        .padding(.top, 4)
    }
}

// MARK: Gen-1 — Classic

struct ClassicStylesView: View {
    @ObservedObject var manager: CameraManager

    var body: some View {
        VStack(spacing: 10) {
            // 5 style dots (horizontal scroll, name under each)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 20) {
                    ForEach(StyleGen1.allCases, id: \.self) { style in
                        Button {
                            manager.gen1Style = style
                        } label: {
                            VStack(spacing: 4) {
                                Circle()
                                    .fill(styleDotColor(style))
                                    .frame(width: 28, height: 28)
                                    .overlay(Circle().stroke(Color.white, lineWidth: manager.gen1Style == style ? 2 : 0))
                                Text(style.rawValue)
                                    .font(.system(size: 10))
                                    .foregroundColor(manager.gen1Style == style ? .yellow : .white)
                            }
                        }
                    }
                }
                .padding(.horizontal, 16)
            }
            LabeledSlider(label: "TONE", value: $manager.gen1Tone, range: -100...100, step: 1)
            LabeledSlider(label: "WARMTH", value: $manager.gen1Warmth, range: -100...100, step: 1)
        }
    }

    private func styleDotColor(_ style: StyleGen1) -> Color {
        switch style {
        case .standard: return .gray
        case .richContrast: return .black
        case .vibrant: return .orange
        case .warm: return .yellow
        case .cool: return .blue
        }
    }
}

// MARK: Gen-2 — Palette

struct PaletteStylesView: View {
    @ObservedObject var manager: CameraManager
    @State private var showMoods = false

    var body: some View {
        VStack(spacing: 10) {
            // Category pills + TONE / COLOR / PALETTE readout
            HStack(spacing: 10) {
                Button("UNDERTONES") { showMoods = false }
                    .buttonStyle(CategoryPillStyle(selected: !showMoods))
                Button("MOODS") { showMoods = true }
                    .buttonStyle(CategoryPillStyle(selected: showMoods))
                Spacer()
                Text("TONE \(Int(manager.gen2Tone))  COLOR \(Int(manager.gen2Color))  PALETTE \(Int(manager.gen2Palette))")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundColor(.white)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .background(Color.white.opacity(0.15))
                    .clipShape(Capsule())
            }
            .padding(.horizontal, 16)

            // Style dots (horizontal scroll, name under each)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 16) {
                    ForEach(showMoods ? StyleGen2.moods : StyleGen2.undertones, id: \.self) { style in
                        Button {
                            manager.gen2Style = style
                        } label: {
                            VStack(spacing: 4) {
                                Circle()
                                    .fill(gen2DotColor(style))
                                    .frame(width: 26, height: 26)
                                    .overlay(Circle().stroke(Color.white, lineWidth: manager.gen2Style == style ? 2 : 0))
                                Text(style.rawValue)
                                    .font(.system(size: 9))
                                    .foregroundColor(manager.gen2Style == style ? .yellow : .white)
                            }
                        }
                    }
                }
                .padding(.horizontal, 16)
            }

            // 2D pad: X = Color, Y = Tone
            StylePadView(
                tone: $manager.gen2Tone,
                color: $manager.gen2Color
            )
            .frame(height: 100)
            .padding(.horizontal, 16)

            LabeledSlider(label: "PALETTE", value: $manager.gen2Palette, range: 0...100, step: 1)
        }
    }

    private func gen2DotColor(_ style: StyleGen2) -> Color {
        switch style {
        case .coolRose: return Color(red: 0.85, green: 0.65, blue: 0.75)
        case .neutral: return .gray
        case .roseGold: return Color(red: 0.85, green: 0.65, blue: 0.55)
        case .gold: return .yellow
        case .amber: return .orange
        case .vibrant: return .pink
        case .natural: return .green
        case .luminous: return .white
        case .dramatic: return .purple
        case .quiet: return Color(red: 0.6, green: 0.7, blue: 0.8)
        case .cosy: return .brown
        case .ethereal: return Color(red: 0.8, green: 0.9, blue: 1.0)
        case .mutedBW: return Color(white: 0.5)
        case .starkBW: return .black
        case .bright: return Color(red: 1.0, green: 0.95, blue: 0.8)
        }
    }
}

// MARK: 2D pad (dot grid + draggable point)

struct StylePadView: View {
    @Binding var tone: Double   // 0...100 (Y: top = bright shadows)
    @Binding var color: Double  // 0...100 (X: left = desaturated)

    var body: some View {
        GeometryReader { geo in
            ZStack {
                // Dotted grid background
                ForEach(0..<9, id: \.self) { row in
                    ForEach(0..<13, id: \.self) { col in
                        Circle()
                            .fill(Color.white.opacity(0.35))
                            .frame(width: 3, height: 3)
                            .position(
                                x: geo.size.width * CGFloat(col) / 12,
                                y: geo.size.height * CGFloat(row) / 8
                            )
                    }
                }
                // Draggable point
                Circle()
                    .fill(Color.white)
                    .frame(width: 22, height: 22)
                    .shadow(radius: 3)
                    .position(
                        x: geo.size.width * CGFloat(color / 100),
                        y: geo.size.height * CGFloat(1 - tone / 100)
                    )
            }
            .contentShape(Rectangle())
            .gesture(
                DragGesture().onChanged { value in
                    color = max(0, min(100, Double(value.location.x / geo.size.width) * 100))
                    tone = max(0, min(100, (1 - Double(value.location.y / geo.size.height)) * 100))
                }
            )
        }
    }
}

// MARK: Shared bits

struct LabeledSlider: View {
    let label: String
    @Binding var value: Double
    let range: ClosedRange<Double>
    let step: Double

    var body: some View {
        HStack(spacing: 12) {
            Text(label)
                .font(.system(size: 11, weight: .semibold))
                .foregroundColor(.white)
                .frame(width: 64, alignment: .leading)
            Slider(value: $value, in: range, step: step)
                .accentColor(.yellow)
            Text("\(Int(value))")
                .font(.system(size: 11, weight: .semibold))
                .foregroundColor(.white)
                .frame(width: 36, alignment: .trailing)
        }
        .padding(.horizontal, 16)
    }
}

struct CategoryPillStyle: ButtonStyle {
    var selected: Bool

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 11, weight: .semibold))
            .foregroundColor(selected ? .black : .white)
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
            .background(selected ? Color.yellow : Color.white.opacity(0.15))
            .clipShape(Capsule())
    }
}
