import Foundation
import Testing

@testable import PanoStore
@testable import PanoUI

private let english = Locale(identifier: "en")
private let turkish = Locale(identifier: "tr")

@Test func settingsTabResolvesEnglishAndTurkish() {
    #expect(SettingsTab.general.localizedLabel(locale: english) == "General")
    #expect(SettingsTab.history.localizedLabel(locale: english) == "History")
    #expect(SettingsTab.privacy.localizedLabel(locale: english) == "Privacy")
    #expect(SettingsTab.about.localizedLabel(locale: english) == "About")

    #expect(SettingsTab.general.localizedLabel(locale: turkish) == "Genel")
    #expect(SettingsTab.history.localizedLabel(locale: turkish) == "Geçmiş")
    #expect(SettingsTab.privacy.localizedLabel(locale: turkish) == "Gizlilik")
    #expect(SettingsTab.about.localizedLabel(locale: turkish) == "Hakkında")
}

@Test func statusBarItemCountPluralizesInEnglishAndTurkish() {
    #expect(StatusBar.itemCountText(shown: 0, total: 0, filtered: false, locale: english) == "0 items")
    #expect(StatusBar.itemCountText(shown: 1, total: 1, filtered: false, locale: english) == "1 item")
    #expect(StatusBar.itemCountText(shown: 5, total: 5, filtered: false, locale: english) == "5 items")
    #expect(StatusBar.itemCountText(shown: 1, total: 1, filtered: true, locale: english) == "1 of 1 item")
    #expect(StatusBar.itemCountText(shown: 2, total: 10, filtered: true, locale: english) == "2 of 10 items")

    #expect(StatusBar.itemCountText(shown: 0, total: 0, filtered: false, locale: turkish) == "0 öğe")
    #expect(StatusBar.itemCountText(shown: 1, total: 1, filtered: false, locale: turkish) == "1 öğe")
    #expect(StatusBar.itemCountText(shown: 5, total: 5, filtered: false, locale: turkish) == "5 öğe")
    #expect(StatusBar.itemCountText(shown: 2, total: 10, filtered: true, locale: turkish) == "2 / 10 öğe")
}

@Test func searchHintsFormatsSingleLocalizedPhraseWithUntranslatedToken() {
    #expect(SearchHints.placeholder(for: "type:code", locale: english) == "Search  try type:code")
    #expect(SearchHints.placeholder(for: "type:code", locale: turkish) == "Ara  type:code deneyin")
    #expect(SearchHints.placeholder(for: "app:xcode", locale: turkish) == "Ara  app:xcode deneyin")
}

@Test func clipRowAgeFormatsEnglishAndTurkishUnits() {
    let now = Date(timeIntervalSince1970: 1_700_000_000)

    #expect(ClipRow.age(now.addingTimeInterval(-15), relativeTo: now, locale: english) == "now")
    #expect(ClipRow.age(now.addingTimeInterval(-300), relativeTo: now, locale: english) == "5m")
    #expect(ClipRow.age(now.addingTimeInterval(-7200), relativeTo: now, locale: english) == "2h")
    #expect(ClipRow.age(now.addingTimeInterval(-259_200), relativeTo: now, locale: english) == "3d")

    #expect(ClipRow.age(now.addingTimeInterval(-15), relativeTo: now, locale: turkish) == "şimdi")
    #expect(ClipRow.age(now.addingTimeInterval(-300), relativeTo: now, locale: turkish) == "5 dk")
    #expect(ClipRow.age(now.addingTimeInterval(-7200), relativeTo: now, locale: turkish) == "2 sa")
    #expect(ClipRow.age(now.addingTimeInterval(-259_200), relativeTo: now, locale: turkish) == "3 gün")
}

@Test func settingsRetentionLabelsPluralizeInEnglishAndTurkish() {
    #expect(SettingsView.retentionDaysLabel(1, locale: english) == "1 day")
    #expect(SettingsView.retentionDaysLabel(7, locale: english) == "1 week")
    #expect(SettingsView.retentionDaysLabel(30, locale: english) == "1 month")
    #expect(SettingsView.retentionDaysLabel(90, locale: english) == "3 months")
    #expect(SettingsView.retentionDaysLabel(365, locale: english) == "1 year")
    #expect(SettingsView.retentionDaysLabel(14, locale: english) == "14 days")

    #expect(SettingsView.retentionDaysLabel(1, locale: turkish) == "1 gün")
    #expect(SettingsView.retentionDaysLabel(7, locale: turkish) == "1 hafta")
    #expect(SettingsView.retentionDaysLabel(30, locale: turkish) == "1 ay")
    #expect(SettingsView.retentionDaysLabel(90, locale: turkish) == "3 ay")
    #expect(SettingsView.retentionDaysLabel(365, locale: turkish) == "1 yıl")
    #expect(SettingsView.retentionDaysLabel(14, locale: turkish) == "14 gün")

    #expect(SettingsView.retentionHoursLabel(1, locale: english) == "1 hour")
    #expect(SettingsView.retentionHoursLabel(4, locale: english) == "4 hours")
    #expect(SettingsView.retentionHoursLabel(1, locale: turkish) == "1 saat")
    #expect(SettingsView.retentionHoursLabel(4, locale: turkish) == "4 saat")
}

@Test func clipKindDisplayNamesResolveEnglishAndTurkish() {
    #expect(ClipRow.kindDisplayName(.richtext, locale: english) == "rich text")
    #expect(ClipRow.kindDisplayName(.richtext, locale: turkish) == "zengin metin")
    #expect(ClipRow.kindDisplayName(.code, locale: turkish) == "kod")
    #expect(ClipRow.kindDisplayName(.image, locale: turkish) == "görsel")
}
