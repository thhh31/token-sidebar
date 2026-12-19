import SwiftUI

extension Provider {
    var tint: Color {
        switch self {
        case .codex: Color(red: 0.70, green: 0.54, blue: 1)
        case .claude: Color(red: 217.0 / 255, green: 119.0 / 255, blue: 87.0 / 255)
        case .antigravity: Color(red: 0.36, green: 0.69, blue: 1)
        case .copilot: Color(red: 0.25, green: 0.73, blue: 0.31)
        case .gemini: Color(red: 0.49, green: 0.61, blue: 1)
        case .opencode: Color(red: 0.94, green: 0.71, blue: 0.35)
        case .amp: Color(red: 0.93, green: 0.42, blue: 0.54)
        case .custom: Color(red: 0.77, green: 0.76, blue: 0.74)
        }
    }
}

/// Use the complete original files, including their transparent margins.
@MainActor
enum Artwork {
    private static let bundle: Bundle = {
        #if SWIFT_PACKAGE
        Bundle.module
        #else
        Bundle.main
        #endif
    }()

    private static func image(_ name: String, extension fileExtension: String, folder: String) -> NSImage? {
        guard let url = bundle.url(forResource: name, withExtension: fileExtension,
                                   subdirectory: "Assets/\(folder)") else { return nil }
        return NSImage(contentsOf: url)
    }

    private static let providerImages: [Provider: NSImage] = [
        .codex: image("openai", extension: "svg", folder: "Providers"),
        .claude: image("claude", extension: "svg", folder: "Providers"),
        .antigravity: image("antigravity", extension: "svg", folder: "Providers"),
        .copilot: image("copilot", extension: "svg", folder: "Providers"),
        .gemini: image("gemini", extension: "svg", folder: "Providers"),
        .opencode: image("opencode", extension: "svg", folder: "Providers"),
        .amp: image("amp", extension: "svg", folder: "Providers"),
        .custom: image("custom", extension: "svg", folder: "Providers"),
    ].compactMapValues { $0 }

    static func provider(_ model: Provider) -> NSImage? { providerImages[model] }

    static let menuBarImage: NSImage? = {
        guard let image = image("menu-symbol", extension: "svg", folder: "Brand") else { return nil }
        image.size = NSSize(width: 17, height: 17)
        image.isTemplate = true
        return image
    }()
}

struct Mark: View {
    let model: Provider
    let size: CGFloat

    /// The OpenAI file includes clear space equal to its mark's width.
    /// Antigravity's icon also has margins. Size the unmodified files so
    /// the visible marks have comparable optical weight.
    private var assetExtent: CGFloat {
        switch model {
        case .codex: size * 2
        case .claude: size
        case .antigravity: size * 1.35
        case .copilot, .gemini, .opencode, .amp, .custom: size * 1.08
        }
    }

    var body: some View {
        Group {
            if let artwork = Artwork.provider(model) {
                Image(nsImage: artwork)
                    .renderingMode(.template)
                    .resizable()
                    .interpolation(.high)
                    .aspectRatio(contentMode: .fit)
                    .frame(width: assetExtent, height: assetExtent)
                    .foregroundStyle(.white)
            } else {
                Text(String(model.name.prefix(1)))
                    .font(.system(size: size, weight: .semibold))
                    .foregroundStyle(.white)
            }
        }
        .frame(width: size * 2, height: size * 2)
        .accessibilityHidden(true)
    }
}
