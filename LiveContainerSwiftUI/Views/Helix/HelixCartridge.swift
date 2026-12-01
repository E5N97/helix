//
//  HelixCartridge.swift
//  Helix
//
//  Games as cartridges in the landscape Cover Flow: a shell tinted from the game's art, grip
//  ridges on top, a label with the art and the name, and a row of ridges along the bottom edge.
//  The selected cartridge lifts, floats gently and catches a light sweep across its label;
//  pressing Play slides it down as if into a slot.
//

import SwiftUI
import UIKit

struct HelixCartridge: View {
    @ObservedObject var app: LCAppModel
    let width: CGFloat
    let selected: Bool

    /// Height for a given width.
    static let aspect: CGFloat = 1.32

    var body: some View {
        let corner = width * 0.075
        let label = width * 0.84
        let tint = HelixCartridgeTint.color(for: app)
        VStack(spacing: 0) {
            // Grip ridges along the top edge.
            VStack(spacing: width * 0.022) {
                ForEach(0..<3, id: \.self) { _ in
                    Capsule()
                        .fill(.black.opacity(0.3))
                        .overlay(alignment: .bottom) {
                            Capsule().fill(.white.opacity(0.14)).frame(height: 1).offset(y: 1)
                        }
                        .frame(height: max(2, width * 0.014))
                }
            }
            .padding(.horizontal, width * 0.3)
            .frame(height: width * 0.17)

            // The label: the game's art with its name printed underneath.
            VStack(spacing: 0) {
                Image(uiImage: app.helixIcon)
                    .resizable().scaledToFill()
                    .frame(width: label, height: label)
                    .clipped()
                    .overlay { HelixLabelShine(active: selected) }
                Text(app.helixName.uppercased())
                    .font(.system(size: max(9, width * 0.062), weight: .heavy))
                    .tracking(0.6)
                    .foregroundStyle(Helix.cream)
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
                    .padding(.horizontal, width * 0.05)
                    .frame(width: label, height: width * 0.15)
                    .background(Helix.ink.opacity(0.9))
            }
            .clipShape(RoundedRectangle(cornerRadius: corner * 0.55, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: corner * 0.55, style: .continuous)
                    .strokeBorder(.black.opacity(0.4), lineWidth: 1)
            }

            Spacer(minLength: 0)

            // Ridges along the bottom edge.
            HStack(spacing: width * 0.024) {
                ForEach(0..<9, id: \.self) { _ in
                    RoundedRectangle(cornerRadius: 1, style: .continuous)
                        .fill(.black.opacity(0.3))
                        .frame(width: width * 0.034, height: width * 0.04)
                }
            }
            .padding(.bottom, width * 0.045)
        }
        .frame(width: width, height: width * Self.aspect)
        .background {
            RoundedRectangle(cornerRadius: corner, style: .continuous)
                .fill(tint)
                .overlay {
                    // Moulded plastic: lighter at the top, darker at the bottom.
                    RoundedRectangle(cornerRadius: corner, style: .continuous)
                        .fill(LinearGradient(colors: [.white.opacity(0.2), .clear, .black.opacity(0.28)],
                                             startPoint: .top, endPoint: .bottom))
                }
        }
        .overlay {
            RoundedRectangle(cornerRadius: corner, style: .continuous)
                .strokeBorder(LinearGradient(colors: [.white.opacity(0.38), .white.opacity(0.06)],
                                             startPoint: .top, endPoint: .bottom), lineWidth: 1)
        }
        .overlay {
            RoundedRectangle(cornerRadius: corner, style: .continuous)
                .strokeBorder(Helix.cream, lineWidth: 2.5)
                .opacity(selected ? 1 : 0)
        }
        .shadow(color: Helix.cream.opacity(selected ? 0.3 : 0), radius: 24)
        .shadow(color: .black.opacity(0.5), radius: 18, y: 12)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(app.helixName)
    }
}

/// A soft band of light that sweeps across the selected cartridge's label every few seconds.
private struct HelixLabelShine: View {
    let active: Bool

    var body: some View {
        GeometryReader { g in
            Rectangle()
                .fill(LinearGradient(colors: [.clear, .white.opacity(0.32), .clear],
                                     startPoint: .leading, endPoint: .trailing))
                .frame(width: g.size.width * 0.45, height: g.size.height * 1.8)
                .rotationEffect(.degrees(18))
                .phaseAnimator([false, true]) { band, crossed in
                    band.offset(x: crossed ? g.size.width * 1.2 : -g.size.width * 0.75, y: -g.size.height * 0.4)
                } animation: { crossed in
                    crossed ? .easeInOut(duration: 1.1).delay(2.4) : nil
                }
        }
        .opacity(active ? 1 : 0)
        .clipped()
        .allowsHitTesting(false)
    }
}

/// The selected cartridge bobs gently, as if held up off the shelf.
struct HelixCartridgeFloat: ViewModifier {
    let active: Bool

    func body(content: Content) -> some View {
        content.phaseAnimator([false, true]) { view, up in
            view.offset(y: active ? (up ? -5 : 2) : 0)
        } animation: { _ in
            .easeInOut(duration: 1.8)
        }
    }
}

/// Each game's shell colour: the average colour of its art, kept rich but dark enough for the
/// cream label text and the dark Library.
@MainActor
enum HelixCartridgeTint {
    private static var cache: [String: Color] = [:]

    static func color(for app: LCAppModel) -> Color {
        if let known = cache[app.helixId] { return known }
        let color = average(app.helixIcon)
        cache[app.helixId] = color
        return color
    }

    private static func average(_ image: UIImage) -> Color {
        let fallback = Color(white: 0.22)
        guard let cg = image.cgImage else { return fallback }
        let side = 8
        var pixels = [UInt8](repeating: 0, count: side * side * 4)
        let drawn = pixels.withUnsafeMutableBytes { buffer -> Bool in
            guard let context = CGContext(data: buffer.baseAddress, width: side, height: side, bitsPerComponent: 8,
                                          bytesPerRow: side * 4, space: CGColorSpaceCreateDeviceRGB(),
                                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
            context.interpolationQuality = .medium
            context.draw(cg, in: CGRect(x: 0, y: 0, width: side, height: side))
            return true
        }
        guard drawn else { return fallback }
        var r = 0.0, g = 0.0, b = 0.0, a = 0.0
        for i in stride(from: 0, to: pixels.count, by: 4) {
            r += Double(pixels[i]); g += Double(pixels[i + 1]); b += Double(pixels[i + 2]); a += Double(pixels[i + 3])
        }
        guard a > 0 else { return fallback }
        // Premultiplied, so dividing by the total alpha gives the colour of the visible pixels.
        var hue: CGFloat = 0, saturation: CGFloat = 0, brightness: CGFloat = 0, alpha: CGFloat = 0
        UIColor(red: r / a, green: g / a, blue: b / a, alpha: 1).getHue(&hue, saturation: &saturation, brightness: &brightness, alpha: &alpha)
        return Color(hue: hue, saturation: min(saturation * 1.1, 0.85), brightness: min(max(brightness, 0.3), 0.55))
    }
}
