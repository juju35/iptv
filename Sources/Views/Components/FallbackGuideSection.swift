import SwiftUI

/// Settings: the public guide that fills what the provider's guides leave out.
struct FallbackGuideSection: View {
    @EnvironmentObject private var store: AppStore
    @EnvironmentObject private var guide: EPGStore
    @AppStorage(FallbackGuideSource.key) private var source = FallbackGuideSource.complete.rawValue
    @AppStorage(FallbackGuideSource.customKey) private var customURL = ""

    var body: some View {
        Section {
            Picker("Fallback guide", selection: $source) {
                ForEach(FallbackGuideSource.allCases) { option in
                    Text(option.label).tag(option.rawValue)
                }
            }
            if source == FallbackGuideSource.custom.rawValue {
                TextField("https://example.com/guide.xml.gz", text: $customURL)
                    .autocorrectionDisabled()
                    #if !os(macOS)
                    .textInputAutocapitalization(.never)
                    .keyboardType(.URL)
                    #endif
                    .onSubmit { reload() }
            }
            if source != FallbackGuideSource.off.rawValue {
                Button {
                    guide.refreshFallback(using: store, force: true)
                } label: {
                    HStack {
                        Text("Refresh the fallback guide")
                        if guide.isLoadingFallback {
                            Spacer()
                            ProgressView()
                        }
                    }
                }
                .disabled(guide.isLoadingFallback)
            }
        } footer: {
            if source == FallbackGuideSource.off.rawValue {
                Text("Off: channels only show what the provider's guides list.")
            } else {
                Text("""
                    Fills in what the provider's guides leave out, such as the programme on now once the \
                    provider stops listing it. Guide by xmltvfr.fr (XML-TV-Fr), updated daily; \
                    \(guide.fallback.count) channels matched by name.
                    """)
            }
        }
        .onChange(of: source) { reload() }
        // The custom address applies once typed (return, or leaving the settings), not at each key.
        .onDisappear {
            if source == FallbackGuideSource.custom.rawValue { reload() }
        }
    }

    private func reload() {
        guide.refreshFallback(using: store, force: true)
    }
}
