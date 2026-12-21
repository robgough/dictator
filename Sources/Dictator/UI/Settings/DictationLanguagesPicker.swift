import SwiftUI

/// "Which languages do you dictate in?" — a summary of the choice and a button
/// that opens the full picker. Used by Settings → General; onboarding embeds
/// `DictationLanguageGrid` directly on its own step.
///
/// The answer lives in `settings.dictationLanguages` (empty = all).
struct DictationLanguagesRow: View {
    @Environment(AppState.self) private var state
    @State private var showingSheet = false

    var body: some View {
        LabeledContent("Languages") {
            HStack(spacing: 8) {
                Text(DictationLanguage.summary(of: state.settings.dictationLanguages))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                Button("Choose…") { showingSheet = true }
            }
        }
        .sheet(isPresented: $showingSheet) {
            DictationLanguagesSheet()
        }
    }
}

private struct DictationLanguagesSheet: View {
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("Which languages do you dictate in?")
                .font(.headline)
                .padding([.horizontal, .top], 20)
                .padding(.bottom, 12)

            ScrollView {
                DictationLanguageGrid()
                    .padding(.horizontal, 20)
                    .padding(.bottom, 12)
            }

            Divider()
            HStack {
                PrimaryDictationLanguagePicker()
                Spacer()
                Button("Done") { dismiss() }
                    .keyboardShortcut(.defaultAction)
            }
            .padding(16)
        }
        .frame(width: 640, height: 620)
    }
}

extension DictatorSettings {
    /// What the language picker offers, from the active engine and model.
    var speechModelFamily: SpeechModelFamily {
        switch transcriptionEngine {
        case .parakeet, .cohere:
            return .parakeet
        case .whisper:
            let languages = ModelCatalog.whisper(id: whisperModelID)?.languageCount ?? 1
            return languages > 1 ? .whisperMultilingual : .englishOnly
        }
    }
}

/// The sectioned picker: Best results, Supported, Results vary — what the
/// current speech model offers — then any chosen language it doesn't, so
/// nothing someone told us they speak disappears when they switch models.
/// `PrimaryDictationLanguagePicker` goes outside the scroll view it sits in,
/// so it's in view whenever it applies.
///
/// Empty means all languages, as before; there's no separate "All" switch.
struct DictationLanguageGrid: View {
    @Environment(AppState.self) private var state

    /// Onboarding moves an English-only Parakeet pick to the default
    /// multilingual one when the answer isn't just English: the next step
    /// downloads it.
    var followsWithModel = false

    private var selected: [DictationLanguage] { state.settings.dictationLanguages }
    private var family: SpeechModelFamily { state.settings.speechModelFamily }

    var body: some View {
        let sections = DictationLanguage.pickerSections(for: family, selected: selected)
        let order = sections.flatMap(\.languages)
        VStack(alignment: .leading, spacing: 18) {
            ForEach(sections) { section in
                VStack(alignment: .leading, spacing: 8) {
                    LanguageSectionHeader(tier: section.tier)
                    EqualHeightGrid(items: section.languages, columns: 4, spacing: 8) { language in
                        LanguageTile(language: language,
                                     isSelected: selected.contains(language),
                                     muted: section.tier == nil) {
                            update(DictationLanguage.toggling(language, in: selected, choices: order))
                        }
                    }
                }
            }
        }
    }

    private func update(_ languages: [DictationLanguage]) {
        state.settings.dictationLanguages = languages
        let primary = state.settings.primaryDictationLanguage
        if primary == nil || !languages.contains(primary!) {
            state.settings.primaryDictationLanguage = languages.first
        }
        if followsWithModel, languages != [.english],
           state.settings.parakeetModelID == "parakeet-tdt-0.6b-v2" {
            state.settings.parakeetModelID = ModelCatalog.defaultParakeet.id
        }
        state.save()
    }
}

/// "Mostly in", shown when two or more languages are chosen: the one
/// spoken punctuation falls back to when a dictation's language is unclear.
struct PrimaryDictationLanguagePicker: View {
    @Environment(AppState.self) private var state

    var body: some View {
        let selected = state.settings.dictationLanguages
        if selected.count >= 2 {
            Picker("Mostly in", selection: Binding(
                get: { state.settings.effectivePrimaryDictationLanguage ?? selected[0] },
                set: { language in
                    state.settings.primaryDictationLanguage = language
                    state.save()
                }
            )) {
                ForEach(selected) { language in
                    Text("\(language.deviceFlag) \(language.nativeName)").tag(language)
                }
            }
            .pickerStyle(.menu)
            .fixedSize()
            .help("When a dictation is too short to tell which language it's in, its spoken punctuation is read in this one.")
        }
    }
}

/// Rows of equal-width tiles where every tile in a row takes the tallest
/// one's height, so a name that wraps ("Bahasa Melayu") doesn't leave its
/// neighbours short. LazyVGrid sizes each cell to its own content.
struct EqualHeightGrid<Item: Identifiable, Cell: View>: View {
    let items: [Item]
    let columns: Int
    let spacing: CGFloat
    @ViewBuilder let cell: (Item) -> Cell

    var body: some View {
        let rows = stride(from: 0, to: items.count, by: columns).map {
            Array(items[$0 ..< min($0 + columns, items.count)])
        }
        VStack(alignment: .leading, spacing: spacing) {
            ForEach(rows.indices, id: \.self) { r in
                HStack(alignment: .top, spacing: spacing) {
                    ForEach(rows[r]) { item in
                        cell(item).frame(maxWidth: .infinity, maxHeight: .infinity)
                    }
                    ForEach(0 ..< (columns - rows[r].count), id: \.self) { _ in
                        Color.clear.frame(maxWidth: .infinity, maxHeight: 0)
                    }
                }
                .fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

private struct LanguageSectionHeader: View {
    let tier: LanguageSupportTier?

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            icon
                .frame(width: 16)
            VStack(alignment: .leading, spacing: 1) {
                Text(tier?.title ?? LanguageSupportTier.unsupportedTitle)
                    .font(.headline)
                    .foregroundStyle(tier == nil ? .secondary : .primary)
                if let tier {
                    Text(tier.subtitle)
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isHeader)
    }

    @ViewBuilder
    private var icon: some View {
        switch tier {
        case .best:
            Image(systemName: "star.fill").foregroundStyle(Color(red: 0.95, green: 0.72, blue: 0.1))
        case .supported:
            Image(systemName: "checkmark").fontWeight(.bold).foregroundStyle(Color.accentColor)
        case .varies:
            Text("≈").font(.headline.weight(.heavy)).foregroundStyle(.orange)
        case nil:
            Image(systemName: "exclamationmark.triangle").foregroundStyle(.secondary)
        }
    }
}

private struct LanguageTile: View {
    let language: DictationLanguage
    let isSelected: Bool
    var muted = false
    let action: () -> Void

    /// A kept language the model doesn't offer reads as set aside, not as
    /// a live choice: grey, not accent.
    private var tint: Color { muted ? .secondary : .accentColor }

    var body: some View {
        let native = language.nativeName
        let local = language.localizedName
        Button(action: action) {
            HStack(alignment: .center, spacing: 8) {
                Text(language.deviceFlag)
                    .font(.system(size: 22))
                VStack(alignment: .leading, spacing: 1) {
                    Text(native)
                        .font(.system(size: 13, weight: .semibold))
                        .fixedSize(horizontal: false, vertical: true)
                        .minimumScaleFactor(0.8)
                    if local.caseInsensitiveCompare(native) != .orderedSame {
                        Text(local)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            .frame(maxWidth: .infinity, minHeight: 48, maxHeight: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .fill(isSelected ? tint.opacity(0.14) : Color.primary.opacity(0.04))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .strokeBorder(isSelected ? tint : Color.primary.opacity(0.1),
                                  lineWidth: isSelected ? 2 : 1)
            )
            .contentShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
            .opacity(muted ? 0.7 : 1)
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(local == native ? native : "\(native), \(local)")
        .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
    }
}
