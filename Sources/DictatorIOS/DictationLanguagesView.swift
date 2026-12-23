import SwiftUI

/// "Which languages do you dictate in?" Pushed from Settings and presented
/// from the onboarding model-choice step.
///
/// Three sections — Best results, Supported, Results vary — of Parakeet's
/// languages (the only engine on iOS; `LanguageSupport.swift` has the
/// measurements), then any chosen language Parakeet doesn't offer, kept so
/// nothing a user picked disappears. Below, with two or more chosen, which
/// one they mostly use.
///
/// Stored as comma-separated codes under `dictationLanguagesKey`; empty means
/// all — there's no separate "All" switch.
struct DictationLanguagesView: View {
    @AppStorage(DictatorIOSSettings.dictationLanguagesKey) private var stored = ""
    @AppStorage(DictatorIOSSettings.primaryDictationLanguageKey) private var storedPrimary = ""

    private var languages: [DictationLanguage] { DictatorIOSSettings.decodeLanguages(stored) }

    var body: some View {
        let sections = DictationLanguage.pickerSections(for: .parakeetMobile, selected: languages)
        let order = sections.flatMap(\.languages)
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                Text("Which languages do you dictate in?")
                    .font(.title3.weight(.semibold))
                    .fixedSize(horizontal: false, vertical: true)
                ForEach(sections) { section in
                    VStack(alignment: .leading, spacing: 10) {
                        IOSLanguageSectionHeader(tier: section.tier)
                        IOSEqualHeightGrid(items: section.languages, columns: 2, spacing: 10) { language in
                            IOSLanguageTile(language: language,
                                            isSelected: languages.contains(language),
                                            muted: section.tier == nil) {
                                update(DictationLanguage.toggling(language, in: languages, choices: order))
                            }
                        }
                    }
                }
            }
            .padding(16)
        }
        .background(Color(.systemGroupedBackground))
        // Pinned under the list, so it's in view whenever it applies.
        .safeAreaInset(edge: .bottom) {
            if languages.count >= 2 {
                HStack {
                    Text("Mostly in")
                        .font(.body.weight(.semibold))
                    Spacer()
                    Picker("Mostly in", selection: Binding(
                        get: { DictationLanguage.effectivePrimary(
                            DictationLanguage(rawValue: storedPrimary), among: languages) ?? languages[0] },
                        set: { storedPrimary = $0.rawValue }
                    )) {
                        ForEach(languages) { language in
                            Text("\(language.deviceFlag) \(language.nativeName)").tag(language)
                        }
                    }
                    .pickerStyle(.menu)
                    .accessibilityHint("When a dictation is too short to tell which language it's in, its spoken punctuation is read in this one.")
                }
                .padding(12)
                .background(RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(Color(.secondarySystemGroupedBackground)))
                .padding(.horizontal, 16)
                .padding(.vertical, 8)
                .background(.bar)
            }
        }
        .navigationTitle("Languages")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func update(_ new: [DictationLanguage]) {
        stored = DictatorIOSSettings.encodeLanguages(new)
        if !new.contains(where: { $0.rawValue == storedPrimary }) {
            storedPrimary = new.first?.rawValue ?? ""
        }
    }
}

/// Rows of equal-width tiles, each row as tall as its tallest tile, so a
/// wrapped name doesn't leave its neighbour short.
private struct IOSEqualHeightGrid<Item: Identifiable, Cell: View>: View {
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

private struct IOSLanguageSectionHeader: View {
    let tier: LanguageSupportTier?

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            icon
                .frame(width: 18)
            VStack(alignment: .leading, spacing: 2) {
                Text(tier?.title ?? LanguageSupportTier.unsupportedTitle)
                    .font(.headline)
                    .foregroundStyle(tier == nil ? .secondary : .primary)
                if let tier {
                    Text(tier.subtitle)
                        .font(.subheadline)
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

private struct IOSLanguageTile: View {
    let language: DictationLanguage
    let isSelected: Bool
    var muted = false
    let action: () -> Void

    private var tint: Color { muted ? .secondary : .accentColor }

    var body: some View {
        let native = language.nativeName
        let local = language.localizedName
        Button(action: action) {
            HStack(spacing: 10) {
                Text(language.deviceFlag)
                    .font(.system(size: 26))
                VStack(alignment: .leading, spacing: 1) {
                    Text(native)
                        .font(.body.weight(.semibold))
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
            .foregroundStyle(.primary)
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
            .frame(maxWidth: .infinity, minHeight: 56, maxHeight: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(isSelected ? tint.opacity(0.14) : Color(.secondarySystemGroupedBackground))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(isSelected ? tint : Color.primary.opacity(0.08),
                                  lineWidth: isSelected ? 2 : 1)
            )
            .contentShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            .opacity(muted ? 0.7 : 1)
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(local == native ? native : "\(native), \(local)")
        .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
    }
}
