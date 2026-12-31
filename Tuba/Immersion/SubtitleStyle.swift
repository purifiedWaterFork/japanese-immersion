import SwiftUI

/// How subtitles look and where they sit over the video.
struct SubtitleStyle: Codable, Equatable {
    enum Face: String, Codable, CaseIterable, Identifiable {
        case gothic, mincho, rounded
        var id: String { rawValue }
        var label: String {
            switch self {
            case .gothic: "Gothic"
            case .mincho: "Mincho"
            case .rounded: "Rounded"
            }
        }
        func font(size: Double, bold: Bool) -> Font {
            switch self {
            case .gothic: .custom(bold ? "HiraginoSans-W7" : "HiraginoSans-W4", size: size)
            case .mincho: .custom(bold ? "HiraMinProN-W6" : "HiraMinProN-W3", size: size)
            case .rounded: .custom("HiraMaruProN-W4", size: size)
            }
        }
    }

    var face = Face.gothic
    var size = 22.0
    var bold = true
    var textColor = 0xFFFFFF
    var backgroundColor = 0x000000
    var backgroundOpacity = 0.65
    var outline = false
    /// Distance from the bottom of the video, as a fraction of its height.
    var lift = 0.0
    var width = 1.0
    var lineSpacing = 0.0

    var font: Font { face.font(size: size, bold: bold) }

    static func color(_ value: Int) -> Color {
        Color(.sRGB, red: Double(value >> 16 & 0xFF) / 255, green: Double(value >> 8 & 0xFF) / 255, blue: Double(value & 0xFF) / 255)
    }

    static func value(of color: Color) -> Int {
        let parts = color.resolve(in: EnvironmentValues())
        func byte(_ channel: Float) -> Int { Int((min(1, max(0, channel)) * 255).rounded()) }
        return byte(parts.red) << 16 | byte(parts.green) << 8 | byte(parts.blue)
    }

    static func stored() -> SubtitleStyle {
        guard let data = UserDefaults.standard.data(forKey: "immersion.style"),
              let style = try? JSONDecoder().decode(SubtitleStyle.self, from: data) else { return SubtitleStyle() }
        return style
    }

    func store() {
        if let data = try? JSONEncoder().encode(self) { UserDefaults.standard.set(data, forKey: "immersion.style") }
    }
}

/// The subtitle box, shared by the player and the settings preview.
struct SubtitleBox: View {
    let style: SubtitleStyle
    let text: String
    let tap: (Int) -> Void

    var body: some View {
        TappableSentence(text: text, lineSpacing: style.lineSpacing, tap: tap)
            .font(style.font)
            .foregroundStyle(SubtitleStyle.color(style.textColor))
            // Stacked tight shadows draw an outline around each glyph.
            .shadow(color: .black.opacity(style.outline ? 1 : 0), radius: 1)
            .shadow(color: .black.opacity(style.outline ? 1 : 0), radius: 1)
            .padding(.horizontal, 10).padding(.vertical, 4)
            .background(SubtitleStyle.color(style.backgroundColor).opacity(style.backgroundOpacity), in: .rect(cornerRadius: 8))
    }
}

struct SubtitleStyleView: View {
    @Environment(ImmersionController.self) private var immersion

    var body: some View {
        @Bindable var immersion = immersion
        Form {
            Section {
                SubtitleBox(style: immersion.style, text: "今日はいい天気ですね。散歩に行きませんか。") { _ in }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 24)
                    .listRowBackground(Color.gray.opacity(0.45))
            }
            Section("Text") {
                Picker("Typeface", selection: $immersion.style.face) {
                    ForEach(SubtitleStyle.Face.allCases) { Text($0.label).tag($0) }
                }
                Toggle("Bold", isOn: $immersion.style.bold)
                slider("Size", $immersion.style.size, 14...48, 1, "\(Int(immersion.style.size))")
                slider("Line spacing", $immersion.style.lineSpacing, 0...16, 1, "\(Int(immersion.style.lineSpacing))")
                ColorPicker("Color", selection: color(\.textColor), supportsOpacity: false)
                Toggle("Outline", isOn: $immersion.style.outline)
            }
            Section("Background") {
                ColorPicker("Color", selection: color(\.backgroundColor), supportsOpacity: false)
                slider("Opacity", $immersion.style.backgroundOpacity, 0...1, 0.05, "\(Int(immersion.style.backgroundOpacity * 100))%")
            }
            Section("Position") {
                slider("Height", $immersion.style.lift, 0...0.8, 0.02, "\(Int(immersion.style.lift * 100))%")
                slider("Width", $immersion.style.width, 0.4...1, 0.05, "\(Int(immersion.style.width * 100))%")
            }
            Button("Reset appearance") { immersion.style = SubtitleStyle() }
        }
        .navigationTitle("Subtitle appearance")
    }

    private func slider(_ title: String, _ value: Binding<Double>, _ range: ClosedRange<Double>, _ step: Double, _ shown: String) -> some View {
        VStack(alignment: .leading) {
            Text("\(title): \(shown)")
            Slider(value: value, in: range, step: step).accessibilityLabel(title)
        }
    }

    private func color(_ path: WritableKeyPath<SubtitleStyle, Int>) -> Binding<Color> {
        Binding(get: { SubtitleStyle.color(immersion.style[keyPath: path]) },
                set: { immersion.style[keyPath: path] = SubtitleStyle.value(of: $0) })
    }
}
