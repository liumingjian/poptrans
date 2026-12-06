import Foundation

extension Unicode.Scalar {
    /// Returns `true` for Unicode letters and numbers considered meaningful text content
    /// (excluding whitespace, punctuation, symbols, and emoji).
    var isPoptransMeaningful: Bool {
        switch properties.generalCategory {
        case .uppercaseLetter, .lowercaseLetter, .titlecaseLetter, .modifierLetter, .otherLetter,
             .decimalNumber, .letterNumber, .otherNumber:
            return true
        default:
            return false
        }
    }
}
