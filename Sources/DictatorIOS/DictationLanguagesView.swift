import SwiftUI

/// "Which languages do you dictate in?" — All, or a list. Pushed from
/// Settings and from the onboarding model-choice step.
///
/// Stored as comma-separated codes under `dictationLanguagesKey`; empty means
/// all. Only Parakeet's languages are offered, since that's the only engine
/// on iOS.
struct DictationLanguagesView: View {
    @AppStorage(DictatorIOSSettings.dictationLanguagesKey) private var stored = ""

    private let choices = DictationLanguage.dictationChoices(parakeetOnly: true)

    private var languages: [DictationLanguage] { DictatorIOSSettings.decodeLanguages(stored) }

    var body: some View {
        List {
            Section {
                Toggle("All languages", isOn: Binding(
                    get: { languages.isEmpty },
                    // Turning "All" off needs somewhere to start from.
                    set: { all in stored = all ? "" : DictatorIOSSettings.encodeLanguages([.english]) }
                ))
            }
            Section {
                ForEach(choices) { language in
                    Toggle(language.label, isOn: Binding(
                        get: { languages.contains(language) },
                        set: { _ in
                            stored = DictatorIOSSettings.encodeLanguages(
                                DictationLanguage.toggling(language, in: languages, choices: choices))
                        }
                    ))
                }
            }
        }
        .navigationTitle("Languages")
        .navigationBarTitleDisplayMode(.inline)
    }
}
