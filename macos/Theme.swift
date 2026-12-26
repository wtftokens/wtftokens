import SwiftUI

enum Ink {
    static func gray(_ light: CGFloat, _ dark: CGFloat) -> Color {
        Color(nsColor: NSColor(name: nil) { appearance in
            let night = appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            return NSColor(white: night ? dark : light, alpha: 1)
        })
    }

    static let text = gray(0.07, 0.98)
    static let inverse = gray(1, 0.06)
    static let muted = gray(0.35, 0.73)
    static let helper = gray(0.64, 0.45)
    static let page = LinearGradient(colors: [gray(1, 0.115), gray(0.95, 0.045)], startPoint: .top, endPoint: .bottom)
    static let silver = LinearGradient(colors: [Color(white: 0.72), .white], startPoint: .leading, endPoint: .trailing)
    static let graphite = LinearGradient(colors: [Color(white: 0.24), Color(white: 0.04)], startPoint: .topLeading, endPoint: .bottomTrailing)
}

struct AllowanceSurface: View {
    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 18, style: .continuous)
        ZStack {
            LinearGradient(colors: [Color(white: 0.13), Color(white: 0.035), Color(white: 0.12)],
                           startPoint: .topLeading, endPoint: .bottomTrailing)
            RadialGradient(colors: [.white.opacity(0.28), .clear], center: .topTrailing,
                           startRadius: 0, endRadius: 190)
            Canvas { context, size in
                for i in 0..<17 {
                    let step = CGFloat(i) * 7
                    var path = Path()
                    path.move(to: CGPoint(x: size.width - 152 + step, y: 0))
                    path.addCurve(to: CGPoint(x: size.width, y: 28 + step),
                                  control1: CGPoint(x: size.width - 112 + step, y: 46),
                                  control2: CGPoint(x: size.width - 42, y: -12 + step))
                    context.stroke(path, with: .color(.white.opacity(0.13)), lineWidth: 0.65)
                }
            }
        }
        .clipShape(shape)
        .overlay(shape.strokeBorder(.white.opacity(0.19), lineWidth: 0.8))
        .shadow(color: .black.opacity(0.16), radius: 6, y: 3)
        .accessibilityHidden(true)
    }
}

extension View {
    func insetSurface() -> some View {
        let shape = RoundedRectangle(cornerRadius: 12, style: .continuous)
        return self.padding(12)
            .background(LinearGradient(colors: [Ink.gray(1, 0.18), Ink.gray(0.975, 0.12)],
                                       startPoint: .top, endPoint: .bottom), in: shape)
            .overlay(shape.strokeBorder(Ink.text.opacity(0.13), lineWidth: 0.8))
            .shadow(color: .black.opacity(0.045), radius: 2, y: 1)
    }
}

struct ChoiceBar<Option: Hashable>: View {
    let options: [Option]
    @Binding var selection: Option
    let label: (Option) -> String
    var body: some View {
        HStack(spacing: 2) {
            ForEach(options, id: \.self) { option in
                let selected = selection == option
                Button { selection = option } label: {
                    Text(label(option)).font(.callout.weight(.semibold))
                        .frame(maxWidth: .infinity).padding(.vertical, 6)
                        .foregroundStyle(selected ? Ink.inverse : Ink.muted)
                        .background {
                            if selected { RoundedRectangle(cornerRadius: 8).fill(Ink.text.gradient) }
                        }.contentShape(Rectangle())
                }.buttonStyle(.plain).accessibilityAddTraits(selected ? .isSelected : [])
            }
        }.padding(3).background(Ink.text.opacity(0.065), in: RoundedRectangle(cornerRadius: 11))
    }
}
