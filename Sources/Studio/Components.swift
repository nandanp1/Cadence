import SwiftUI

struct CadenceMark: Shape {
    func path(in rect: CGRect) -> Path {
        let w = rect.width/32, h = rect.height/32
        let bars = [(4.0,15.0,22.0), (10.0,9.0,26.0), (16.0,5.0,22.0), (22.0,9.0,16.0)]
        var p = Path()
        for (x, y, end) in bars {
            p.move(to: CGPoint(x: x*w, y: (y+2)*h))
            p.addLine(to: CGPoint(x: (x+4)*w, y: y*h))
            p.addLine(to: CGPoint(x: (x+4)*w, y: end*h))
            p.addLine(to: CGPoint(x: x*w, y: (end+2)*h))
            p.closeSubpath()
        }
        return p
    }
}

struct SectionLabel: View {
    var title: String
    init(_ title: String) { self.title = title }
    var body: some View { Text(title.uppercased()).font(.system(size: 9, weight: .semibold, design: .monospaced)).tracking(1.5).foregroundStyle(.secondary) }
}

struct ToolButton: View {
    var icon: String, label: String
    var on = false
    var action: () -> Void
    var body: some View {
        Button(action: action) {
            Image(systemName: icon).font(.system(size: 13, weight: .medium))
                .foregroundStyle(on ? Color.amber : Color.white.opacity(0.78)).frame(width: 28, height: 28)
                .contentShape(Rectangle())
        }.buttonStyle(.plain).help(label).accessibilityLabel(label)
    }
}
struct CapsuleAction: ButtonStyle {
    var primary = false
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.font(.system(size: 12, weight: .semibold)).padding(.horizontal, 13).frame(height: 32)
            .background(primary ? Color.amber : Color.white.opacity(0.055), in: RoundedRectangle(cornerRadius: 8))
            .overlay { RoundedRectangle(cornerRadius: 8).strokeBorder(primary ? Color.clear : Color.white.opacity(0.12)) }
            .foregroundStyle(primary ? Color.black : .white).opacity(configuration.isPressed ? 0.72 : 1)
    }
}
struct CoverArt: View {
    let image: NSImage?
    var body: some View {
        Group {
            if let image { Image(nsImage: image).resizable().aspectRatio(contentMode: .fill) }
            else { ZStack { Color.panelBG; Image(systemName: "waveform").foregroundStyle(Color.amber) } }
        }.clipShape(RoundedRectangle(cornerRadius: 5))
    }
}
func clockText(_ value: Double) -> String {
    let seconds = value.isFinite ? Int(max(0,value)) : 0
    return String(format: "%d:%02d", seconds/60, seconds%60)
}
