import Foundation
import Testing

@testable import PanoStore
@testable import PanoUI

private func language(_ code: String) -> Bundle {
    // `String(localized:locale:)` only changes number formatting; the language follows the bundle.
    Bundle.module.path(forResource: code, ofType: "lproj").flatMap(Bundle.init(path:)) ?? .main
}

private let english = language("en")
private let turkish = language("tr")

@Test func settingsTabResolvesEnglishAndTurkish() {
    #expect(SettingsTab.general.localizedLabel(bundle: english) == "General")
    #expect(SettingsTab.history.localizedLabel(bundle: english) == "History")
    #expect(SettingsTab.privacy.localizedLabel(bundle: english) == "Privacy")
    #expect(SettingsTab.about.localizedLabel(bundle: english) == "About")

    #expect(SettingsTab.general.localizedLabel(bundle: turkish) == "Genel")
    #expect(SettingsTab.history.localizedLabel(bundle: turkish) == "Geçmiş")
    #expect(SettingsTab.privacy.localizedLabel(bundle: turkish) == "Gizlilik")
    #expect(SettingsTab.about.localizedLabel(bundle: turkish) == "Hakkında")
}

@Test func statusBarItemCountPluralizesInEnglishAndTurkish() {
    #expect(StatusBar.itemCountText(shown: 0, total: 0, filtered: false, bundle: english) == "0 items")
    #expect(StatusBar.itemCountText(shown: 1, total: 1, filtered: false, bundle: english) == "1 item")
    #expect(StatusBar.itemCountText(shown: 5, total: 5, filtered: false, bundle: english) == "5 items")
    #expect(StatusBar.itemCountText(shown: 1, total: 1, filtered: true, bundle: english) == "1 of 1 item")
    #expect(StatusBar.itemCountText(shown: 2, total: 10, filtered: true, bundle: english) == "2 of 10 items")

    #expect(StatusBar.itemCountText(shown: 0, total: 0, filtered: false, bundle: turkish) == "0 öğe")
    #expect(StatusBar.itemCountText(shown: 1, total: 1, filtered: false, bundle: turkish) == "1 öğe")
    #expect(StatusBar.itemCountText(shown: 5, total: 5, filtered: false, bundle: turkish) == "5 öğe")
    #expect(StatusBar.itemCountText(shown: 2, total: 10, filtered: true, bundle: turkish) == "2 / 10 öğe")
}

@Test func searchHintsFormatsSingleLocalizedPhraseWithUntranslatedToken() {
    #expect(SearchHints.placeholder(for: "type:code", bundle: english) == "Search  try type:code")
    #expect(SearchHints.placeholder(for: "type:code", bundle: turkish) == "Ara  type:code deneyin")
    #expect(SearchHints.placeholder(for: "app:xcode", bundle: turkish) == "Ara  app:xcode deneyin")
}

@Test func clipRowAgeFormatsEnglishAndTurkishUnits() {
    let now = Date(timeIntervalSince1970: 1_700_000_000)

    #expect(ClipRow.age(now.addingTimeInterval(-15), relativeTo: now, bundle: english) == "now")
    #expect(ClipRow.age(now.addingTimeInterval(-300), relativeTo: now, bundle: english) == "5m")
    #expect(ClipRow.age(now.addingTimeInterval(-7200), relativeTo: now, bundle: english) == "2h")
    #expect(ClipRow.age(now.addingTimeInterval(-259_200), relativeTo: now, bundle: english) == "3d")

    #expect(ClipRow.age(now.addingTimeInterval(-15), relativeTo: now, bundle: turkish) == "şimdi")
    #expect(ClipRow.age(now.addingTimeInterval(-300), relativeTo: now, bundle: turkish) == "5 dk")
    #expect(ClipRow.age(now.addingTimeInterval(-7200), relativeTo: now, bundle: turkish) == "2 sa")
    #expect(ClipRow.age(now.addingTimeInterval(-259_200), relativeTo: now, bundle: turkish) == "3 gün")
}

@Test func settingsRetentionLabelsPluralizeInEnglishAndTurkish() {
    #expect(SettingsView.retentionDaysLabel(1, bundle: english) == "1 day")
    #expect(SettingsView.retentionDaysLabel(7, bundle: english) == "1 week")
    #expect(SettingsView.retentionDaysLabel(30, bundle: english) == "1 month")
    #expect(SettingsView.retentionDaysLabel(90, bundle: english) == "3 months")
    #expect(SettingsView.retentionDaysLabel(365, bundle: english) == "1 year")
    #expect(SettingsView.retentionDaysLabel(14, bundle: english) == "14 days")

    #expect(SettingsView.retentionDaysLabel(1, bundle: turkish) == "1 gün")
    #expect(SettingsView.retentionDaysLabel(7, bundle: turkish) == "1 hafta")
    #expect(SettingsView.retentionDaysLabel(30, bundle: turkish) == "1 ay")
    #expect(SettingsView.retentionDaysLabel(90, bundle: turkish) == "3 ay")
    #expect(SettingsView.retentionDaysLabel(365, bundle: turkish) == "1 yıl")
    #expect(SettingsView.retentionDaysLabel(14, bundle: turkish) == "14 gün")

    #expect(SettingsView.retentionHoursLabel(1, bundle: english) == "1 hour")
    #expect(SettingsView.retentionHoursLabel(4, bundle: english) == "4 hours")
    #expect(SettingsView.retentionHoursLabel(1, bundle: turkish) == "1 saat")
    #expect(SettingsView.retentionHoursLabel(4, bundle: turkish) == "4 saat")
}

@Test func clipKindDisplayNamesResolveEnglishAndTurkish() {
    #expect(ClipRow.kindDisplayName(.richtext, bundle: english) == "rich text")
    #expect(ClipRow.kindDisplayName(.richtext, bundle: turkish) == "zengin metin")
    #expect(ClipRow.kindDisplayName(.code, bundle: turkish) == "kod")
    #expect(ClipRow.kindDisplayName(.image, bundle: turkish) == "görsel")
}
