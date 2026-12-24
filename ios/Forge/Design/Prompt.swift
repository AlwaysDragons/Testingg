import SwiftUI

/// Placeholder text for TextField / SecureField `prompt:`. The system placeholder measured ~1.7:1 in
/// light mode; `DS.Palette.secondary` meets 4.5:1. Usage:
/// `TextField("Title", text: $x, prompt: .dsPrompt("Title"))`
extension Text {
    static func dsPrompt(_ key: LocalizedStringKey) -> Text {
        Text(key).foregroundStyle(DS.Palette.secondary)
    }

    @_disfavoredOverload
    static func dsPrompt<S: StringProtocol>(_ string: S) -> Text {
        Text(string).foregroundStyle(DS.Palette.secondary)
    }
}
