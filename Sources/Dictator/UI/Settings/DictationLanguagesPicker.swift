import SwiftUI

/// "Which languages do you dictate in?" — a summary of the choice and a button
/// that opens the full list. Shared by onboarding and Settings → General.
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
    @Environment(AppState.self) private var state
    @Environment(\.dismiss) private var dismiss

    private let choices = DictationLanguage.dictationChoices(parakeetOnly: false)

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("Languages you dictate in")
                .font(.headline)
                .padding([.horizontal, .top], 20)
                .padding(.bottom, 12)

            Form {
                Section {
                    Toggle("All languages", isOn: Binding(
                        get: { state.settings.dictationLanguages.isEmpty },
                        set: { all in
                            // Turning "All" off needs somewhere to start from.
                            update(all ? [] : [.english])
                        }
                    ))
                }
                Section {
                    ForEach(choices) { language in
                        Toggle(language.label, isOn: Binding(
                            get: { state.settings.dictationLanguages.contains(language) },
                            set: { _ in
                                update(DictationLanguage.toggling(
                                    language, in: state.settings.dictationLanguages, choices: choices))
                            }
                        ))
                    }
                }
            }
            .formStyle(.grouped)

            HStack {
                Spacer()
                Button("Done") { dismiss() }
                    .keyboardShortcut(.defaultAction)
            }
            .padding(20)
        }
        .frame(width: 360, height: 520)
    }

    private func update(_ languages: [DictationLanguage]) {
        state.settings.dictationLanguages = languages
        state.save()
    }
}
