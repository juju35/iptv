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
                Resolves the providers' addresses through an encrypted resolver, when the network's DNS blocks \
                them. With VLC, only HTTP streams use it.
                """)
        }
        .onChange(of: choice) { EncryptedDNS.apply() }
        .onChange(of: customURL) { EncryptedDNS.apply() }
    }
}
