import SwiftUI

/// A capability worth seeing before picking a model. Shared by Dictator's
/// Models pane and Dictator Meetings' Models tab, so the same model carries
/// the same glyphs and tooltips in both apps; each app picks which features
/// matter on its own rows.
enum ModelFeature: Hashable {
    /// Transcribes this many languages (more than English).
    case languages(Int)
    /// Formats dictation in other languages without translating it.
    case keepsLanguage
    case vision
    case chat
    case meetings

    var symbol: String {
        switch self {
        case .languages, .keepsLanguage: "globe"
        case .vision: "eye"
        case .chat: "bubble.left.and.bubble.right"
        case .meetings: "person.2"
        }
    }

    var help: String {
        switch self {
        case .languages(let n): "Transcribes \(n) languages"
        case .keepsLanguage: "Formats languages other than English without translating them"
        case .vision: "Reads screenshots, for names on screen and assistant context"
        case .chat: "Works in the chat window, with tools"
        case .meetings: "Writes meeting notes in Dictator Meetings"
        }
    }

    static func of(_ model: LLMModel) -> [ModelFeature] {
        var out: [ModelFeature] = []
        if model.keepsLanguage { out.append(.keepsLanguage) }
        if model.visionCapable { out.append(.vision) }
        if model.chatCapable { out.append(.chat) }
        if model.meetingsCapable { out.append(.meetings) }
        return out
    }

    static func transcribing(_ languageCount: Int) -> [ModelFeature] {
        languageCount > 1 ? [.languages(languageCount)] : []
    }
}

/// The row of feature glyphs after a model's name. The body is a bare
/// `ForEach`, so inside the row's `HStack` each glyph is laid out as a direct
/// child with the stack's own spacing, exactly as when the loop was inline.
struct ModelFeatureGlyphs: View {
    let features: [ModelFeature]

    var body: some View {
        ForEach(features, id: \.self) { feature in
            Image(systemName: feature.symbol)
                .font(.caption)
                .foregroundStyle(.secondary)
                .help(feature.help)
                .accessibilityLabel(feature.help)
        }
    }
}
