import SwiftUI

/// Settings: the encrypted DNS resolver the app uses, for providers blocked by the network's DNS.
struct DNSSection: View {
    @AppStorage(EncryptedDNS.key) private var choice = EncryptedDNS.system.rawValue
    @AppStorage(EncryptedDNS.customKey) private var customURL = ""

    var body: some View {
        Section {
            Picker("DNS", selection: $choice) {
                ForEach(EncryptedDNS.allCases) { option in
                    Text(option.label).tag(option.rawValue)
                }
            }
            if choice == EncryptedDNS.custom.rawValue {
                TextField("https://dns.example.com/dns-query", text: $customURL)
                    .autocorrectionDisabled()
                    #if !os(macOS)
                    .textInputAutocapitalization(.never)
                    .keyboardType(.URL)
                    #endif
                    .onSubmit { EncryptedDNS.apply() }
            }
        } header: {
            Text("Network")
        } footer: {
            Text("""
                Resolves names through an encrypted resolver, for privacy or when the network's DNS is \
                unreliable. Names only known to your local network are no longer found.
                """)
        }
        .onChange(of: choice) { EncryptedDNS.apply() }
        // The custom address applies once typed (return, or leaving the settings), not at each key.
        .onDisappear { EncryptedDNS.apply() }
    }
}
