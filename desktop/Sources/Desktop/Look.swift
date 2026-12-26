import AppKit
import CoreImage.CIFilterBuiltins
import SwiftUI

/// The same black and white as the phone app.
enum Look {
    static let background = Color(red: 0x0C / 255, green: 0x10 / 255, blue: 0x14 / 255)
    static let card = Color(red: 0x19 / 255, green: 0x1C / 255, blue: 0x1F / 255)
    static let raised = Color(red: 0x2C / 255, green: 0x32 / 255, blue: 0x38 / 255)
    static let muted = Color(red: 0xAA / 255, green: 0xAB / 255, blue: 0xAD / 255)
    static let good = Color(red: 0.36, green: 0.82, blue: 0.52)
    static let warning = Color(red: 1, green: 0.72, blue: 0.3)
    static let working = LinearGradient(
        colors: [Color(red: 1, green: 0.72, blue: 0.4), Color(red: 0.93, green: 0.33, blue: 0.25), Color(red: 0.16, green: 0.55, blue: 0.7)],
        startPoint: .leading, endPoint: .trailing,
    )
}

struct Card<Content: View>: View {
    @ViewBuilder var content: Content
    var body: some View {
        VStack(alignment: .leading, spacing: 10) { content }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Look.card, in: .rect(cornerRadius: 16))
    }
}

struct Pill: ButtonStyle {
    var strong = false
    @Environment(\.isEnabled) private var enabled
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.callout.weight(.medium))
            .padding(.horizontal, 14).padding(.vertical, 6)
            .foregroundStyle(strong ? Look.background : .white)
            .background(strong ? Color.white : Look.raised, in: .capsule)
            .opacity(configuration.isPressed ? 0.7 : enabled ? 1 : 0.4)
            .contentShape(.capsule)
    }
}

/// The logo in one colour: a finished half, the cut, and the shot.
enum MenuIcon {
    static func image(filled: Double, strength: Double) -> NSImage {
        let image = NSImage(size: NSSize(width: 21, height: 16), flipped: false) { _ in
            NSColor.black.withAlphaComponent(strength * filled).setFill()
            let left = NSBezierPath()
            left.move(to: NSPoint(x: 9, y: 3))
            left.line(to: NSPoint(x: 9, y: 13))
            left.appendArc(withCenter: NSPoint(x: 4, y: 10), radius: 3, startAngle: 90, endAngle: 180)
            left.appendArc(withCenter: NSPoint(x: 4, y: 6), radius: 3, startAngle: 180, endAngle: 270)
            left.close()
            left.fill()
            NSColor.black.withAlphaComponent(strength).set()
            let lines = NSBezierPath()
            lines.lineWidth = 1.5
            lines.lineCapStyle = .round
            lines.move(to: NSPoint(x: 11, y: 1))
            lines.line(to: NSPoint(x: 11, y: 15))
            lines.move(to: NSPoint(x: 13.2, y: 12.3))
            lines.line(to: NSPoint(x: 17, y: 12.3))
            lines.appendArc(withCenter: NSPoint(x: 17, y: 9.8), radius: 2.5, startAngle: 90, endAngle: 0, clockwise: true)
            lines.appendArc(withCenter: NSPoint(x: 17, y: 6.2), radius: 2.5, startAngle: 0, endAngle: -90, clockwise: true)
            lines.line(to: NSPoint(x: 13.2, y: 3.7))
            lines.stroke()
            let play = NSBezierPath()
            play.move(to: NSPoint(x: 14, y: 6))
            play.line(to: NSPoint(x: 14, y: 10))
            play.line(to: NSPoint(x: 17, y: 8))
            play.close()
            play.fill()
            return true
        }
        image.isTemplate = true
        return image
    }
}

enum QRCode {
    static func image(_ text: String) -> NSImage? {
        let filter = CIFilter.qrCodeGenerator()
        filter.message = Data(text.utf8)
        filter.correctionLevel = "L"
        guard let small = filter.outputImage else { return nil }
        let large = small.transformed(by: CGAffineTransform(scaleX: 8, y: 8))
        guard let picture = CIContext().createCGImage(large, from: large.extent) else { return nil }
        return NSImage(cgImage: picture, size: large.extent.size)
    }
}

enum Clipboard {
    /// Pairing codes hold a secret, so clipboard managers should not keep them.
    @MainActor static func copy(_ text: String, secret: Bool = false) {
        let board = NSPasteboard.general
        board.clearContents()
        board.setString(text, forType: .string)
        if secret { board.setString("", forType: .init("org.nspasteboard.ConcealedType")) }
    }
}
