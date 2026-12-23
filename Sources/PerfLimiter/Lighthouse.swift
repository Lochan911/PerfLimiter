// Lighthouse.swift — the shared look: a quiet copper-to-teal ground, and Tolly, the lamp-keeper drawing.
import SwiftUI

/// Laid over the window material, so light, dark and Increase Contrast keep working.
struct LighthouseGround: View {
    @Environment(\.colorSchemeContrast) private var contrast
    var body: some View {
        if contrast != .increased {
            LinearGradient(colors: [Palette.cpu.opacity(0.10), .clear, Palette.accent.opacity(0.14)], startPoint: .topLeading, endPoint: .bottomTrailing)
                .allowsHitTesting(false).accessibilityHidden(true)
        }
    }
}

/// An original drawing made for these projects. He is only a picture here: PerfLimiter has no AI in it.
struct Tolly: View {
    var height: CGFloat = 72
    static let picture = NSImage(data: Data(svg.utf8))
    var body: some View {
        if let p = Self.picture {
            Image(nsImage: p).resizable().aspectRatio(120.0 / 132, contentMode: .fit).frame(height: height)
                .accessibilityLabel("Tolly, a small copper and teal lantern robot")
        }
    }
    static let svg = #"""
<svg role="img" aria-labelledby="tolly" viewBox="0 0 120 132" xmlns="http://www.w3.org/2000/svg">
<title id="tolly">Tolly, a small copper and teal lantern robot</title>
<circle cx="60" cy="58" r="50" fill="#f7e3b6" opacity=".2"/>
<path d="M50 14a10 10 0 0 1 20 0" fill="none" stroke="#8a4a22" stroke-width="4"/>
<path d="M27 36c2-14 16-22 33-22s31 8 33 22z" fill="#c8743a"/>
<path d="M35 31c4-8 13-12 22-12" fill="none" stroke="#fff" stroke-opacity=".45" stroke-width="3" stroke-linecap="round"/>
<rect x="22" y="35" width="76" height="7" rx="3.500" fill="#8a4a22"/>
<rect x="29" y="42" width="62" height="36" rx="9" fill="#fff3d6"/>
<rect x="29" y="42" width="62" height="36" rx="9" fill="#f7e3b6" opacity=".8"/>
<path d="M34 72V50q0-4 4-4h5" fill="none" stroke="#fff" stroke-opacity=".7" stroke-width="2.500" stroke-linecap="round"/>
<g fill="#0b2f35" stroke="#0b2f35" stroke-width="0">
<rect x="46" y="51" width="7" height="14" rx="3.500"/>
<rect x="67" y="51" width="7" height="14" rx="3.500"/>
</g>
<rect x="24" y="77" width="72" height="7" rx="3.500" fill="#8a4a22"/>
<path d="M31 84h58l5 28q0 6-6 6H32q-6 0-6-6z" fill="#0f5c63"/>
<path d="M27 105h66l1 7q0 6-6 6H32q-6 0-6-6z" fill="#0a3c43"/>
<circle cx="60" cy="96" r="7.500" fill="#c8743a"/>
<path d="M56.500 92.500h7l-4 7.500" fill="none" stroke="#fff3d6" stroke-width="2" stroke-linecap="round" stroke-linejoin="round"/>
<path d="M29 90q-13 3-13 15" fill="none" stroke="#0a3c43" stroke-width="6" stroke-linecap="round"/>
<path d="M91 90q13-3 14-16" fill="none" stroke="#0a3c43" stroke-width="6" stroke-linecap="round"/>
<path d="M105 74V52" stroke="#8a4a22" stroke-width="3" stroke-linecap="round"/>
<path d="M106 52l12 5-12 6z" fill="#c8743a"/>
<rect x="37" y="117" width="16" height="9" rx="4" fill="#8a4a22"/>
<rect x="67" y="117" width="16" height="9" rx="4" fill="#8a4a22"/>
</svg>
"""#
}
