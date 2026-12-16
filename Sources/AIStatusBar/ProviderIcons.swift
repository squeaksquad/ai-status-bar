import AppKit
import AIStatusBarCore

/// Small provider logos drawn in place of the provider names in the menu bar and floating bar.
@MainActor
enum ProviderIcons {
    // Claude and OpenAI glyphs from Simple Icons (CC0). Antigravity is a simplified arch in the app's colors.
    private static let claudeSVG = """
    <svg viewBox="0 0 24 24" xmlns="http://www.w3.org/2000/svg"><path d="m4.7144 15.9555 4.7174-2.6471.079-.2307-.079-.1275h-.2307l-.7893-.0486-2.6956-.0729-2.3375-.0971-2.2646-.1214-.5707-.1215-.5343-.7042.0546-.3522.4797-.3218.686.0608 1.5179.1032 2.2767.1578 1.6514.0972 2.4468.255h.3886l.0546-.1579-.1336-.0971-.1032-.0972L6.973 9.8356l-2.55-1.6879-1.3356-.9714-.7225-.4918-.3643-.4614-.1578-1.0078.6557-.7225.8803.0607.2246.0607.8925.686 1.9064 1.4754 2.4893 1.8336.3643.3035.1457-.1032.0182-.0728-.164-.2733-1.3539-2.4467-1.445-2.4893-.6435-1.032-.17-.6194c-.0607-.255-.1032-.4674-.1032-.7285L6.287.1335 6.6997 0l.9957.1336.419.3642.6192 1.4147 1.0018 2.2282 1.5543 3.0296.4553.8985.2429.8318.091.255h.1579v-.1457l.1275-1.706.2368-2.0947.2307-2.6957.0789-.7589.3764-.9107.7468-.4918.5828.2793.4797.686-.0668.4433-.2853 1.8517-.5586 2.9021-.3643 1.9429h.2125l.2429-.2429.9835-1.3053 1.6514-2.0643.7286-.8196.85-.9046.5464-.4311h1.0321l.759 1.1293-.34 1.1657-1.0625 1.3478-.8804 1.1414-1.2628 1.7-.7893 1.36.0729.1093.1882-.0183 2.8535-.607 1.5421-.2794 1.8396-.3157.8318.3886.091.3946-.3278.8075-1.967.4857-2.3072.4614-3.4364.8136-.0425.0304.0486.0607 1.5482.1457.6618.0364h1.621l3.0175.2247.7892.522.4736.6376-.079.4857-1.2142.6193-1.6393-.3886-3.825-.9107-1.3113-.3279h-.1822v.1093l1.0929 1.0686 2.0035 1.8092 2.5075 2.3314.1275.5768-.3218.4554-.34-.0486-2.2039-1.6575-.85-.7468-1.9246-1.621h-.1275v.17l.4432.6496 2.3436 3.5214.1214 1.0807-.17.3521-.6071.2125-.6679-.1214-1.3721-1.9246L14.38 17.959l-1.1414-1.9428-.1397.079-.674 7.2552-.3156.3703-.7286.2793-.6071-.4614-.3218-.7468.3218-1.4753.3886-1.9246.3157-1.53.2853-1.9004.17-.6314-.0121-.0425-.1397.0182-1.4328 1.9672-2.1796 2.9446-1.7243 1.8456-.4128.164-.7164-.3704.0667-.6618.4008-.5889 2.386-3.0357 1.4389-1.882.929-1.0868-.0062-.1579h-.0546l-6.3385 4.1164-1.1293.1457-.4857-.4554.0608-.7467.2307-.2429 1.9064-1.3114Z" fill="#D97757"/></svg>
    """

    private static let openAISVG = """
    <svg viewBox="0 0 24 24" xmlns="http://www.w3.org/2000/svg"><path d="M22.2819 9.8211a5.9847 5.9847 0 0 0-.5157-4.9108 6.0462 6.0462 0 0 0-6.5098-2.9A6.0651 6.0651 0 0 0 4.9807 4.1818a5.9847 5.9847 0 0 0-3.9977 2.9 6.0462 6.0462 0 0 0 .7427 7.0966 5.98 5.98 0 0 0 .511 4.9107 6.051 6.051 0 0 0 6.5146 2.9001A5.9847 5.9847 0 0 0 13.2599 24a6.0557 6.0557 0 0 0 5.7718-4.2058 5.9894 5.9894 0 0 0 3.9977-2.9001 6.0557 6.0557 0 0 0-.7475-7.0729zm-9.022 12.6081a4.4755 4.4755 0 0 1-2.8764-1.0408l.1419-.0804 4.7783-2.7582a.7948.7948 0 0 0 .3927-.6813v-6.7369l2.02 1.1686a.071.071 0 0 1 .038.052v5.5826a4.504 4.504 0 0 1-4.4945 4.4944zm-9.6607-4.1254a4.4708 4.4708 0 0 1-.5346-3.0137l.142.0852 4.783 2.7582a.7712.7712 0 0 0 .7806 0l5.8428-3.3685v2.3324a.0804.0804 0 0 1-.0332.0615L9.74 19.9502a4.4992 4.4992 0 0 1-6.1408-1.6464zM2.3408 7.8956a4.485 4.485 0 0 1 2.3655-1.9728V11.6a.7664.7664 0 0 0 .3879.6765l5.8144 3.3543-2.0201 1.1685a.0757.0757 0 0 1-.071 0l-4.8303-2.7865A4.504 4.504 0 0 1 2.3408 7.872zm16.5963 3.8558L13.1038 8.364 15.1192 7.2a.0757.0757 0 0 1 .071 0l4.8303 2.7913a4.4944 4.4944 0 0 1-.6765 8.1042v-5.6772a.79.79 0 0 0-.407-.667zm2.0107-3.0231l-.142-.0852-4.7735-2.7818a.7759.7759 0 0 0-.7854 0L9.409 9.2297V6.8974a.0662.0662 0 0 1 .0284-.0615l4.8303-2.7866a4.4992 4.4992 0 0 1 6.6802 4.66zM8.3065 12.863l-2.02-1.1638a.0804.0804 0 0 1-.038-.0567V6.0742a4.4992 4.4992 0 0 1 7.3757-3.4537l-.142.0805L8.704 5.459a.7948.7948 0 0 0-.3927.6813zm1.0976-2.3654l2.602-1.4998 2.6069 1.4998v2.9994l-2.5974 1.4997-2.6067-1.4997Z" fill="#000"/></svg>
    """

    private static let antigravitySVG = """
    <svg viewBox="0 0 24 24" xmlns="http://www.w3.org/2000/svg"><defs><linearGradient id="g" x1="0" y1="1" x2="1" y2="0"><stop offset="0" stop-color="#4285F4"/><stop offset="0.45" stop-color="#4285F4"/><stop offset="0.62" stop-color="#34A853"/><stop offset="0.78" stop-color="#FBBC04"/><stop offset="1" stop-color="#EA4335"/></linearGradient></defs><path d="M3.2 21 C7.2 17.6 8.6 3.2 12 3.2 C15.4 3.2 16.8 17.6 20.8 21" fill="none" stroke="url(#g)" stroke-width="3.6" stroke-linecap="round"/></svg>
    """

    // Basalt's favicon: six gray hexes, tinted to the text color here, around an ember-gradient hex.
    private static let basaltHexesSVG = """
    <svg viewBox="0.02 0.02 63.96 63.96" xmlns="http://www.w3.org/2000/svg"><g fill="#000"><polygon points="53.67,20.10 63.98,26.05 63.98,37.95 53.67,43.90 43.36,37.95 43.36,26.05"/><polygon points="42.83,38.87 53.13,44.81 53.13,56.72 42.83,62.66 32.52,56.72 32.52,44.81"/><polygon points="21.17,38.87 31.48,44.81 31.48,56.72 21.17,62.66 10.87,56.72 10.87,44.81"/><polygon points="10.33,20.10 20.64,26.05 20.64,37.95 10.33,43.90 0.02,37.95 0.02,26.05"/><polygon points="21.17,1.34 31.48,7.29 31.48,19.19 21.17,25.14 10.87,19.19 10.87,7.29"/><polygon points="42.83,1.34 53.13,7.29 53.13,19.19 42.83,25.14 32.52,19.19 32.52,7.29"/></g></svg>
    """

    private static let basaltEmberSVG = """
    <svg viewBox="0.02 0.02 63.96 63.96" xmlns="http://www.w3.org/2000/svg"><defs><linearGradient id="ember" x1="0" y1="0" x2="1" y2="1"><stop offset="0" stop-color="#FFC566"/><stop offset="0.55" stop-color="#F2662B"/><stop offset="1" stop-color="#C9461C"/></linearGradient></defs><polygon points="32.00,20.10 42.31,26.05 42.31,37.95 32.00,43.90 21.69,37.95 21.69,26.05" fill="url(#ember)"/></svg>
    """

    private static var cache: [String: NSImage] = [:]

    /// Yellow reads poorly on a light menu bar, so waiting is orange there and yellow in dark mode.
    /// Yellow for quotas getting low; a darker yellow keeps it readable on a light menu bar.
    static let cautionColor = NSColor(name: nil) { appearance in
        appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
            ? .systemYellow
            : NSColor(srgbRed: 0.72, green: 0.55, blue: 0.0, alpha: 1)
    }

    static let pendingColor = NSColor(name: nil) { appearance in
        appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? .systemYellow : .systemOrange
    }

    /// A logo for `provider`, or nil if none. `monoColor` tints single-color logos (OpenAI) to match
    /// the surrounding text; it is resolved at draw time, so dynamic colors follow light/dark mode.
    static func image(for provider: String, size: CGFloat, monoColor: NSColor) -> NSImage? {
        let svg: String
        var tint: NSColor?
        switch provider {
        case "claude": svg = claudeSVG
        case "codex": svg = openAISVG; tint = monoColor
        case "antigravity": svg = antigravitySVG
        case "basalt": return basaltImage(size: size, monoColor: monoColor, working: true)
        case "basalt-idle": return basaltImage(size: size, monoColor: monoColor, working: false)
        default: return nil
        }
        guard let source = svgImage(svg, key: provider) else { return nil }
        let image = NSImage(size: NSSize(width: size, height: size), flipped: false) { rect in
            source.draw(in: rect)
            if let tint {
                tint.set()
                rect.fill(using: .sourceAtop)
            }
            return true
        }
        return image
    }

    /// The ember center stays orange while Basalt is working and turns gray otherwise.
    private static func basaltImage(size: CGFloat, monoColor: NSColor, working: Bool) -> NSImage? {
        guard let hexes = svgImage(basaltHexesSVG, key: "basalt-hexes"),
              let ember = svgImage(basaltEmberSVG, key: "basalt-ember") else { return nil }
        return NSImage(size: NSSize(width: size, height: size), flipped: false) { rect in
            // Tint the hexes in their own layer so the ember center keeps its colors.
            let tinted = NSImage(size: rect.size, flipped: false) { r in
                hexes.draw(in: r)
                monoColor.set()
                r.fill(using: .sourceAtop)
                return true
            }
            tinted.draw(in: rect, from: .zero, operation: .sourceOver, fraction: 0.6)
            if working {
                ember.draw(in: rect)
            } else {
                let gray = NSImage(size: rect.size, flipped: false) { r in
                    ember.draw(in: r)
                    NSColor.systemGray.set()
                    r.fill(using: .sourceAtop)
                    return true
                }
                gray.draw(in: rect)
            }
            return true
        }
    }

    private static func svgImage(_ svg: String, key: String) -> NSImage? {
        if let cached = cache[key] { return cached }
        guard let image = NSImage(data: Data(svg.utf8)) else { return nil }
        cache[key] = image
        return image
    }

    /// Builds bar text where each provider segment's name is replaced by its logo.
    static func attributedBar(
        _ segments: [BarSegment],
        separator: String,
        font: NSFont,
        separatorColor: NSColor,
        monoColor: NSColor,
        color: (BarSegment) -> NSColor,
        spanColor: (StatusTone) -> NSColor?
    ) -> NSMutableAttributedString {
        let out = NSMutableAttributedString()
        let iconSize = (font.pointSize + 2).rounded()
        for (index, segment) in segments.enumerated() {
            if index > 0 {
                out.append(NSAttributedString(string: separator, attributes: [.font: font, .foregroundColor: separatorColor]))
            }
            let attrs: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: color(segment)]
            if let provider = segment.provider,
               let icon = image(for: provider, size: iconSize, monoColor: monoColor) {
                let attachment = NSTextAttachment()
                attachment.image = icon
                // Center the logo on the text's cap height.
                attachment.bounds = CGRect(x: 0, y: (font.capHeight - iconSize) / 2, width: iconSize, height: iconSize)
                let iconString = NSMutableAttributedString(attachment: attachment)
                iconString.addAttributes(attrs, range: NSRange(location: 0, length: iconString.length))
                out.append(iconString)
                out.append(NSAttributedString(string: " ", attributes: attrs))
                for span in segment.spans {
                    var spanAttrs = attrs
                    if span.tone != .normal, let c = spanColor(span.tone) {
                        spanAttrs[.foregroundColor] = c
                    }
                    out.append(NSAttributedString(string: span.text, attributes: spanAttrs))
                }
            } else {
                out.append(NSAttributedString(string: segment.text, attributes: attrs))
            }
        }
        return out
    }
}
