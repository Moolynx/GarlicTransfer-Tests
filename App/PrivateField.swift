import SwiftUI

/// A box for something private. In Privacy Mode it shows dots.
struct PrivateField: View {
    let title: LocalizedStringKey
    @Binding var text: String
    @AppStorage("privacyMode") private var hidden = false

    init(_ title: LocalizedStringKey, text: Binding<String>) {
        self.title = title
        _text = text
    }

    var body: some View { if hidden { SecureField(title, text: $text).textContentType(.none) } else { TextField(title, text: $text) } }
}

/// Only lets through what can be part of an Account ID: 16 of 0 to 9 and a to f.
func accountDigits(_ text: Binding<String>) -> Binding<String> {
    Binding { text.wrappedValue } set: { typed in text.wrappedValue = String(typed.lowercased().filter { $0.isASCII && $0.isHexDigit }.prefix(16)) }
}
