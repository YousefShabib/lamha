import SwiftUI

/// The two languages of the interface. Each text sits next to its translation where it is used: L("عربي", "English").
enum Lang {
    /// What a new install starts with: Arabic on an Arabic Mac, English everywhere else.
    static var system: String { Locale.preferredLanguages.first?.hasPrefix("ar") == true ? "ar" : "en" }
    static var english: Bool { UserDefaults.standard.string(forKey: "language") != "ar" }
    static var locale: Locale { Locale(identifier: english ? "en" : "ar") }
    static var direction: LayoutDirection { english ? .leftToRight : .rightToLeft }
    /// Where text starts, for views whose layout itself is never mirrored.
    static var edge: HorizontalAlignment { english ? .leading : .trailing }
    static var side: Alignment { english ? .leading : .trailing }
}

func L(_ ar: String, _ en: String) -> String { Lang.english ? en : ar }
