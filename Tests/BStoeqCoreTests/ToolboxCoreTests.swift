import CoreGraphics
import XCTest
@testable import BStoeqCore

private let turkish = Locale(identifier: "tr"), english = Locale(identifier: "en")

final class ToolCatalogTests: XCTestCase {
    func testTheCatalogHoldsAllToolsOnceWithTextsInEveryLanguage() {
        XCTAssertEqual(ToolKind.allCases.count, 56)
        for language in [AppLanguage.turkish, .english, .german] {
            let localizer = Localizer(language: language)
            XCTAssertEqual(Set(ToolKind.allCases.map { localizer.text($0.titleKey) }).count, 56, "two tools share a name in \(language)")
            for key in ToolKind.allCases.flatMap({ [$0.titleKey, $0.detailKey] }) + ToolCategory.allCases.map(\.titleKey) + WindowRegion.allCases.map(\.titleKey)
                + TextTransform.allCases.map(\.titleKey) + MenuReadout.allCases.map(\.titleKey) + SleepTimerAction.allCases.map(\.titleKey) {
                XCTAssertNotNil(Localizer.catalog[key], "\(key) is not in the catalog")
            }
        }
    }
    func testEveryToolBelongsToACategoryAndIsFoundByItsName() {
        let localizer = Localizer(language: .english)
        XCTAssertTrue(ToolCategory.allCases.allSatisfy { category in ToolKind.allCases.contains { $0.category == category } })
        for tool in ToolKind.allCases { XCTAssertTrue(ToolKind.search(localizer.text(tool.titleKey), using: localizer).contains(tool), tool.rawValue) }
        XCTAssertEqual(ToolKind.search("  ", using: localizer), ToolKind.allCases)
        XCTAssertEqual(ToolKind.search("zzzz", using: localizer), [])
    }
}

final class TextTransformTests: XCTestCase {
    func testLetterCaseFollowsTheLanguage() {
        XCTAssertEqual(TextTransform.uppercase.apply("ince ırmak", locale: turkish), "İNCE IRMAK")
        XCTAssertEqual(TextTransform.uppercase.apply("ince", locale: english), "INCE")
        XCTAssertEqual(TextTransform.lowercase.apply("IŞIK İZİ", locale: turkish), "ışık izi")
        XCTAssertEqual(TextTransform.title.apply("istanbul'da DON'T stop", locale: english), "Istanbul'da Don't Stop")
        XCTAssertEqual(TextTransform.sentence.apply("MERHABA. nasılsın? sürüm 3.5 iyi\nyeni satır", locale: turkish), "Merhaba. Nasılsın? Sürüm 3.5 iyi\nYeni satır")
        XCTAssertEqual(TextTransform.sentence.apply("“GELDİM.” DEDİ. NASILSIN? (OLDU.) SONRA (SAAT 5 VB.) GELDİ. “GEL!” DEDİ. “ŞEY...” DEDİ.", locale: turkish),
                       "“Geldim.” dedi. Nasılsın? (Oldu.) Sonra (saat 5 vb.) geldi. “Gel!” dedi. “Şey...” dedi.")
        XCTAssertEqual(TextTransform.sentence.apply("\"HELLO.\" SHE LEFT. (OK.) THEN she paid 3.5 (!) euros at example.com) and [see p. 3.] more. „NA GUT.“ DANN", locale: english),
                       "\"Hello.\" She left. (Ok.) Then she paid 3.5 (!) euros at example.com) and [see p. 3.] more. „Na gut.“ Dann")
    }
    func testProgrammerCases() {
        XCTAssertEqual(TextTransform.camel.apply("Hello big-World", locale: english), "helloBigWorld")
        XCTAssertEqual(TextTransform.snake.apply("helloBigWorld 2", locale: english), "hello_big_world_2")
        XCTAssertEqual(TextTransform.kebab.apply("Hello  World\nsecond Line", locale: english), "hello-world\nsecond-line")
    }
    func testLines() {
        XCTAssertEqual(TextTransform.trimLines.apply("  a \r\n b", locale: english), "a\nb")
        XCTAssertEqual(TextTransform.removeEmptyLines.apply("a\n\n  \nb", locale: english), "a\nb")
        XCTAssertEqual(TextTransform.removeDuplicateLines.apply("a\nb\na", locale: english), "a\nb")
        XCTAssertEqual(TextTransform.sortLines.apply("item 10\nçam\nitem 2\ncam\ndam", locale: turkish), "cam\nçam\ndam\nitem 2\nitem 10")
        XCTAssertEqual(TextTransform.reverseLines.apply("1\n2\n3", locale: english), "3\n2\n1")
        XCTAssertEqual(TextTransform.sortLines.apply("b\na\n", locale: english), "a\nb\n"); XCTAssertEqual(TextTransform.sortLines.apply("\n", locale: english), "\n")
        XCTAssertEqual(TextTransform.reverseLines.apply("1\r\n2\r\n3\r\n", locale: english), "3\n2\n1\n")
        XCTAssertEqual(TextTransform.reverseText.apply("a👨‍👩‍👧b", locale: english), "b👨‍👩‍👧a")
        var turn = false
        XCTAssertEqual(TextTransform.random.apply("abcd", locale: english, coin: { turn.toggle(); return turn }), "AbCd")
    }
    func testNothingBreaksOnEmptyText() {
        for transform in TextTransform.allCases { XCTAssertEqual(transform.apply("", locale: turkish), "") }
        let empty = TextTransform.count(""), some = TextTransform.count("bir iki\nüç")
        XCTAssertEqual([empty.characters, empty.words, empty.lines], [0, 0, 0]); XCTAssertEqual([some.characters, some.words, some.lines], [10, 3, 2])
    }
}

final class ChecksumTests: XCTestCase {
    private func digests(_ data: Data) throws -> [ChecksumAlgorithm: String] {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try data.write(to: url); defer { try? FileManager.default.removeItem(at: url) }
        return try Checksum.file(url)
    }
    func testKnownDigests() throws {
        let found = try digests(Data("123456789".utf8))
        XCTAssertEqual(found[.crc32], "cbf43926"); XCTAssertEqual(found[.md5], "25f9e794323b453885f5181f1b624d0b")
        XCTAssertEqual(found[.sha1], "f7c3bc1d808e04732adf679965ccc34ca7ae3441")
        XCTAssertEqual(found[.sha256], "15e2b0d3c33891ebb0f1ef609ec419420c20e320ce94c65fbc8c3312448eb225")
        XCTAssertEqual(found[.sha512]?.count, 128)
        XCTAssertEqual(try digests(Data())[.md5], "d41d8cd98f00b204e9800998ecf8427e")
    }
    func testPastedDigestsAreUnderstood() throws {
        let found = try digests(Data("123456789".utf8)), sha = try XCTUnwrap(found[.sha256])
        for text in [sha, sha.uppercased(), "  \(sha)\n", "sha256:\(sha)", "\(sha)  file.dmg", "SHA256: \(sha)", "SHA256 (a b.dmg) = \(sha)", "SHA256(file.iso)= \(sha)"] { XCTAssertEqual(Checksum.match(text, in: found), .sha256, text) }
        XCTAssertEqual(Checksum.match("CBF4 3926", in: found), .crc32)
        XCTAssertNil(Checksum.match(String(sha.dropLast()), in: found)); XCTAssertNil(Checksum.match("", in: found))
    }
    func testDigestsAreFoundBetweenOtherText() throws {
        let found = try digests(Data("123456789".utf8)), sha = try XCTUnwrap(found[.sha256]), md5 = try XCTUnwrap(found[.md5]), wrong = String(sha.reversed())
        let pairs = stride(from: 0, to: 64, by: 2).map { String(sha.dropFirst($0).prefix(2)) }
        for text in ["\(sha)  a=b.iso", "\(sha)  2024", "\(sha) *cafe", "SHA256 Checksum: \(sha)", "SHA-256 hash: \(sha)", "SHA256 \(sha)", "sha256 \"\(sha)\"", "\(sha).", pairs.joined(separator: ":"),
                     "Algorithm : SHA256\nHash      : \(sha.uppercased())\nPath      : C:\\a.txt", "SHA256 hash of a.txt:\n\(pairs.joined(separator: " "))\nCertUtil: -hashfile command completed successfully.",
                     "MD5: \(md5)\nSHA-256: \(sha)", "sha256-FeKw08M4keuw8e9gnsQZQgwg4yDOlMZfvIwzEkSOsiU="] { XCTAssertEqual(Checksum.match(text, in: found), .sha256, text) }
        XCTAssertEqual(Checksum.match("\(md5)  deadbeef", in: found), .md5)
        for text in ["0xCBF43926", "CRC32: 0xcbf43926", "a.txt CBF43926"] { XCTAssertEqual(Checksum.match(text, in: found), .crc32, text) }
        // Anybody can make a file with a given CRC32; in a name it must not hide that the real digest differs.
        for text in ["\(wrong)  cbf43926.iso", "sha256-\(Data(sha.utf8).base64EncodedString())", "cbf439260", "abc"] { XCTAssertNil(Checksum.match(text, in: found), text) }
    }
    func testCancelling() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try Data([1]).write(to: url); defer { try? FileManager.default.removeItem(at: url) }
        XCTAssertThrowsError(try Checksum.file(url, isCancelled: { true })) { XCTAssertTrue($0 is CancellationError) }
    }
}

final class ScheduleTests: XCTestCase {
    private var calendar: Calendar { var calendar = Calendar(identifier: .gregorian); calendar.timeZone = TimeZone(identifier: "Europe/Istanbul")!; return calendar }
    private func date(_ text: String) -> Date { let f = DateFormatter(); f.locale = Locale(identifier: "en_US_POSIX"); f.timeZone = calendar.timeZone; f.dateFormat = "yyyy-MM-dd HH:mm:ss"; return f.date(from: text)! }

    func testAlarms() {
        var alarm = Alarm(); alarm.hour = 7; alarm.minute = 30
        XCTAssertEqual(alarm.nextFire(after: date("2026-12-24 06:00:00"), calendar: calendar), date("2026-12-24 07:30:00"))
        XCTAssertEqual(alarm.nextFire(after: date("2026-12-24 07:30:00"), calendar: calendar), date("2026-12-25 07:30:00"))
        alarm.weekdays = [2, 6] // Monday, Friday; the 24th is a Thursday
        XCTAssertEqual(alarm.nextFire(after: date("2026-12-24 08:00:00"), calendar: calendar), date("2026-12-25 07:30:00"))
        XCTAssertEqual(alarm.nextFire(after: date("2026-12-25 08:00:00"), calendar: calendar), date("2026-12-28 07:30:00"))
        alarm.enabled = false; XCTAssertNil(alarm.nextFire(after: Date(), calendar: calendar))
        alarm.enabled = true; alarm.hour = 99; XCTAssertNil(alarm.nextFire(after: Date(), calendar: calendar))
    }
    func testASnoozeIsPartOfTheAlarm() throws {
        let rings = date("2026-12-24 07:30:00"), later = rings + 300; var alarm = Alarm(); alarm.hour = 7; alarm.minute = 30
        alarm.rang(); XCTAssertFalse(alarm.enabled); alarm.snooze(until: later); alarm = try JSONDecoder().decode(Alarm.self, from: JSONEncoder().encode(alarm))
        XCTAssertEqual(alarm.nextFire(after: rings, calendar: calendar), later); XCTAssertEqual(alarm.nextFire(after: later + 9000, calendar: calendar), later, "nobody heard it yet")
        alarm.rang(); XCTAssertNil(alarm.nextFire(after: later, calendar: calendar)); alarm.enabled = true; XCTAssertEqual(alarm.nextFire(after: later, calendar: calendar), rings + 86400)
        alarm.weekdays = Set(1...7); alarm.snooze(until: later); XCTAssertEqual(alarm.nextFire(after: rings, calendar: calendar), later); alarm.rang(); XCTAssertEqual(alarm.nextFire(after: later, calendar: calendar), rings + 86400)
        alarm.snooze(until: later); alarm.enabled = false; alarm.enabled = true; XCTAssertEqual(alarm.nextFire(after: rings, calendar: calendar), rings + 86400, "switching it off ends the snooze")
        alarm.enabled = false; alarm.snooze(until: later); XCTAssertNil(alarm.nextFire(after: rings, calendar: calendar))
    }
    func testAnHourThatComesTwiceRingsOnce() throws {
        for (zone, month, day, hour) in [("Europe/Berlin", 10, 25, 2), ("Africa/Cairo", 10, 29, 23), ("Australia/Lord_Howe", 4, 5, 1)] {
            var calendar = calendar; calendar.timeZone = try XCTUnwrap(TimeZone(identifier: zone)); var alarm = Alarm(); alarm.hour = hour; alarm.minute = 45; alarm.weekdays = Set(1...7)
            var last = try XCTUnwrap(calendar.date(from: DateComponents(year: 2026, month: month, day: day - 1))), days: [Int] = []
            // Three days, each moment looking back to the one before, as the app does.
            for _ in 0..<148 { let now = last + 1800; if let due = alarm.nextFire(after: last, calendar: calendar), due <= now { days.append(calendar.component(.day, from: due)) }; last = now }
            XCTAssertEqual(days, [day - 1, day, day + 1], zone)
        }
    }
    func testStopwatch() {
        let start = Date(timeIntervalSince1970: 1000); var watch = Stopwatch()
        watch.lap(at: start); XCTAssertEqual(watch.laps, [])
        watch.start(at: start); watch.lap(at: start + 5); watch.pause(at: start + 10)
        XCTAssertEqual(watch.elapsed(at: start + 500), 10); watch.start(at: start + 100)
        XCTAssertEqual(watch.elapsed(at: start + 103), 13); XCTAssertEqual(watch.laps, [5]); watch.reset(); XCTAssertEqual(watch, Stopwatch())
    }
    func testCountdown() {
        let now = Date(timeIntervalSince1970: 1000); var timer = Countdown(duration: 60)
        XCTAssertFalse(timer.active); timer.start(at: now); XCTAssertEqual(timer.remaining(at: now + 20), 40)
        timer.pause(at: now + 20); XCTAssertTrue(timer.active); XCTAssertFalse(timer.finished(at: now + 500)); XCTAssertEqual(timer.remaining(at: now + 500), 40)
        timer.start(at: now + 500); XCTAssertFalse(timer.finished(at: now + 539)); XCTAssertTrue(timer.finished(at: now + 540))
        timer.reset(); timer.extend(by: 300, at: now); XCTAssertEqual(timer.remaining(at: now), 300)
        XCTAssertEqual(timer.progress(at: now), 0); XCTAssertEqual(timer.progress(at: now + 150), 0.5); timer.reset(); timer.start(at: now); XCTAssertEqual(timer.progress(at: now + 30), 0.5)
        XCTAssertEqual(Countdown(duration: -5).duration, 0)
    }
    func testBreaks() {
        let now = Date(timeIntervalSince1970: 1000); var plan = BreakPlan(workMinutes: 50, restMinutes: 10, now: now)
        XCTAssertNil(plan.advance(at: now + 2999)); XCTAssertEqual(plan.advance(at: now + 3000), .rest); XCTAssertEqual(plan.remaining(at: now + 3000), 600)
        XCTAssertEqual(plan.advance(at: now + 3600), .work); plan.postpone(minutes: 5, at: now); XCTAssertEqual(plan.remaining(at: now), 300)
        // A night asleep counts as a rest.
        XCTAssertEqual(plan.advance(at: now + 30000), .work)
    }
    func testDaysAreCountedByTheCalendar() {
        let item = DateCountdown(name: "x", date: date("2026-12-25 00:01:00"), calendar: calendar)
        XCTAssertEqual(item.days(from: date("2026-12-24 23:59:00"), calendar: calendar), 1); XCTAssertEqual(item.days(from: date("2026-12-25 23:59:00"), calendar: calendar), 0)
        XCTAssertEqual(item.days(from: date("2026-12-27 00:00:00"), calendar: calendar), -2)
    }
    func testADayIsTheSameInEveryZone() throws {
        defer { NSTimeZone.default = NSTimeZone.system }
        func at(_ year: Int, _ month: Int, _ day: Int, _ hour: Int, _ zone: String) throws -> (Date, Calendar) {
            var calendar = calendar; calendar.timeZone = try XCTUnwrap(TimeZone(identifier: zone)); return (try XCTUnwrap(calendar.date(from: DateComponents(year: year, month: month, day: day, hour: hour, minute: 54))), calendar)
        }
        // An earlier build stored the moment at which the page was opened, moved to the chosen day.
        for hour in [0, 23] {
            NSTimeZone.default = calendar.timeZone; let json = #"{"id":"\#(UUID())","name":"x","date":\#(try at(2027, 1, 1, hour, "Europe/Istanbul").0.timeIntervalSinceReferenceDate)}"#
            let item = try JSONDecoder().decode(DateCountdown.self, from: Data(json.utf8)), stored = try JSONEncoder().encode(item)
            for zone in ["Europe/Istanbul", "Asia/Tokyo", "Europe/Berlin", "Pacific/Kiritimati", "Pacific/Pago_Pago"] {
                let (now, calendar) = try at(2026, 12, 25, 23 - hour, zone); NSTimeZone.default = calendar.timeZone; XCTAssertEqual(item.days(from: now, calendar: calendar), 7, zone)
                XCTAssertEqual(try JSONDecoder().decode(DateCountdown.self, from: stored), item, zone)
            }
            XCTAssertEqual(item.date.formatted(.iso8601), "2027-01-01T12:00:00Z")
        }
        // Where the clocks go forward at midnight, a day has no such time.
        for (zone, month, day) in [("Africa/Cairo", 4, 24), ("Asia/Beirut", 3, 29), ("America/Havana", 3, 8), ("America/Santiago", 9, 6)] {
            let (now, calendar) = try at(2026, month, day, 12, zone); XCTAssertEqual(DateCountdown(name: "", date: try at(2026, month, day + 1, 0, zone).0, calendar: calendar).days(from: now, calendar: calendar), 1, zone)
        }
    }
    func testClockTexts() {
        XCTAssertEqual(ClockText.duration(3723), "1:02:03"); XCTAssertEqual(ClockText.duration(59.2, roundUp: true), "01:00"); XCTAssertEqual(ClockText.duration(59.99, tenths: true, separator: ","), "00:59,9")
        XCTAssertEqual(ClockText.duration(-3), "00:00"); XCTAssertEqual(ClockText.duration(.infinity), "00:00")
    }
    func testWorldTime() throws {
        let winter = date("2026-01-10 12:00:00"), summer = date("2026-07-10 12:00:00"), home = TimeZone(identifier: "Europe/Istanbul")!
        XCTAssertEqual(WorldClock.difference("Europe/Berlin", home: home, at: winter), -2); XCTAssertEqual(WorldClock.difference("Europe/Berlin", home: home, at: summer), -1)
        XCTAssertEqual(WorldClock.differenceText(WorldClock.difference("Asia/Kolkata", home: home, at: winter) ?? 0), "+2:30"); XCTAssertEqual(WorldClock.differenceText(-2), "−2"); XCTAssertEqual(WorldClock.differenceText(0), "0")
        XCTAssertTrue(WorldClock.isDaytime("Europe/Istanbul", at: winter)); XCTAssertFalse(WorldClock.isDaytime("America/Los_Angeles", at: winter))
        XCTAssertEqual(WorldClock.search("new y", locale: english).first, "America/New_York"); XCTAssertTrue(WorldClock.search("japon", locale: turkish).contains("Asia/Tokyo"))
        XCTAssertEqual(WorldClock.search("", locale: english), []); XCTAssertNil(WorldClock.difference("Mars/Base", at: winter))
    }
    func testCitiesHaveTheirNameInEveryLanguage() {
        let german = Locale(identifier: "de")
        for (text, name, locale) in [("londra", "Londra", turkish), ("Atina", "Atina", turkish), ("Vienna", "Viyana", turkish), ("Wien", "Wien", german), ("Tokio", "Tokio", german), ("Kolkata", "Kolkata", english)] {
            XCTAssertEqual(WorldClock.search(text, locale: locale).map { WorldClock.city($0, locale: locale) }, [name])
        }
        XCTAssertEqual(WorldClock.city("Europe/Athens", locale: turkish), "Atina"); XCTAssertEqual(WorldClock.city("Mars/New_Base", locale: german), "New Base")
        XCTAssertEqual(WorldClock.city("America/Montreal", locale: english), "Montreal", "macOS calls it Toronto"); XCTAssertGreaterThan(WorldClock.search("argentina", locale: english).count, 8)
        for locale in [turkish, english, german] { let all = WorldClock.search("/", locale: locale).map { WorldClock.city($0, locale: locale) }; XCTAssertGreaterThan(all.count, 400); XCTAssertEqual(all.count, Set(all).count) }
    }
}

final class WindowRegionTests: XCTestCase {
    func testNeighboursMeetWithoutAGap() {
        let area = CGRect(x: 10, y: 25, width: 1511, height: 957), size = CGSize(width: 800, height: 600)
        func frame(_ region: WindowRegion) -> CGRect { region.frame(in: area, window: size) }
        XCTAssertEqual(frame(.leftHalf).maxX, frame(.rightHalf).minX); XCTAssertEqual(frame(.topHalf).maxY, frame(.bottomHalf).minY)
        XCTAssertEqual(frame(.leftThird).maxX, frame(.middleThird).minX); XCTAssertEqual(frame(.middleThird).maxX, frame(.rightThird).minX)
        XCTAssertEqual(frame(.leftTwoThirds).maxX, frame(.rightThird).minX); XCTAssertEqual(frame(.maximize), area)
        for region in WindowRegion.allCases { XCTAssertTrue(area.contains(frame(region)), region.rawValue) }
        XCTAssertEqual(frame(.center).size, size); XCTAssertEqual(WindowRegion.center.frame(in: area, window: CGSize(width: 9000, height: 9000)).size, area.size)
    }
    func testSnapping() {
        let screen = CGRect(x: 1512, y: -200, width: 3440, height: 1440)
        func snap(_ x: CGFloat, _ y: CGFloat) -> WindowRegion? { WindowRegion.snap(pointer: CGPoint(x: x, y: y), screen: screen) }
        XCTAssertEqual(snap(1512, 500), .leftHalf); XCTAssertEqual(snap(4951, 500), .rightHalf); XCTAssertEqual(snap(1513, -190), .topLeft); XCTAssertEqual(snap(4951, 1239), .bottomRight)
        XCTAssertEqual(snap(3000, -200), .maximize); XCTAssertEqual(snap(1700, 1239), .leftThird); XCTAssertEqual(snap(4800, 1239), .rightThird); XCTAssertNil(snap(3000, 500)); XCTAssertNil(snap(0, 0))
    }
    func testAWindowThatStaysTooLargeIsKeptOnTheScreen() {
        let area = CGRect(x: 0, y: 39, width: 2056, height: 1212)
        func origin(_ x: CGFloat, _ y: CGFloat, _ width: CGFloat, _ height: CGFloat) -> CGPoint { WindowRegion.origin(of: CGRect(x: x, y: y, width: width, height: height), inside: area) }
        XCTAssertEqual(origin(1028, 39, 1200, 1212), CGPoint(x: 856, y: 39)); XCTAssertEqual(origin(0, 645, 2056, 800), CGPoint(x: 0, y: 451)); XCTAssertEqual(origin(1028, 39, 1028, 1212), CGPoint(x: 1028, y: 39), "one that fits stays")
        XCTAssertEqual(origin(500, 500, 3000, 2000), CGPoint(x: 0, y: 39), "larger than the screen: its title bar has to be in reach")
    }
    func testShortcutsAreDistinctAndFlippingIsItsOwnInverse() {
        XCTAssertEqual(Set(WindowRegion.allCases.map(\.key.code)).count, WindowRegion.allCases.count)
        let rect = CGRect(x: 5, y: 10, width: 100, height: 50)
        XCTAssertEqual(WindowRegion.flip(rect, mainHeight: 1000).minY, 940); XCTAssertEqual(WindowRegion.flip(WindowRegion.flip(rect, mainHeight: 1000), mainHeight: 1000), rect)
    }
}

final class UnitConverterTests: XCTestCase {
    private let rates = ExchangeRates(day: "2026-12-24", perEuro: ["EUR": 1, "USD": 1.2, "TRY": 48])
    private func parse(_ text: String, rates: ExchangeRates? = nil) -> BStoeqCore.UnitConverter.Query? { UnitConverter.parse(text, rates: rates, locale: english) }
    private func answer(_ text: String, rates: ExchangeRates? = nil) -> Double? { parse(text, rates: rates).flatMap { UnitConverter.results($0, rates: rates).first?.value } }

    func testWhatPeopleType() throws {
        let cases: [(String, Double)] = [("5km mi", 3.106855961), ("12,5 inç cm", 31.75), ("3 ft to m", 0.9144), ("20 kg kaç lb", 44.09245244), ("100 °C °F", 212), ("-40 c f", -40),
                                         ("1.234,5 m km", 1.2345), ("1,234.5 m km", 1.2345), ("2 su bardağı ml", 473.176473), ("8 fl oz ml", 236.588236), ("5 mW W", 0.005), ("5 MW kW", 5000),
                                         ("90 km/sa mph", 55.92340730), ("1 km/s m/s", 1000), ("100 Mbit MB", 12.5), ("1 GiB MB", 1073.741824), ("5 L/100 km mpg", 47.0429167), ("20 km/L L/100 km", 5),
                                         ("10 centimeters inches", 3.937007874), ("500 milliliters cups", 2.113376419), ("5 litres gallons", 1.320860262), ("68 degrees fahrenheit celsius", 20),
                                         ("5 liters per 100 km to miles per gallon", 47.0429167), ("20 Grad Celsius", 68), ("5 Kilometer in Metern", 5000), ("3 Unzen Gramm", 85.04856938),
                                         ("20 derece", 68), ("180 derece radyan", .pi), ("5 KN N", 5000), ("5 nm lb·ft", 3.687810746),
                                         ("100 Mb MB", 12.5), ("100 mb MB", 100), ("8 Gb GB", 1), ("5 mPa Pa", 0.005), ("5 MPa Pa", 5_000_000)]
        for (text, value) in cases { XCTAssertEqual(try XCTUnwrap(answer(text), text), value, accuracy: abs(value) * 1e-6 + 1e-9, text) }
    }
    func testNonsenseIsRefused() {
        XCTAssertEqual(parse("100 Nm")?.from.quantity, .torque); XCTAssertEqual(parse("100 nm")?.from.quantity, .length); XCTAssertEqual(answer("5 kN N"), 5000)
        XCTAssertEqual(DayText.format("2026-12-24", .turkish), "24 Aralık 2026"); XCTAssertEqual(DayText.format("x", .turkish), "x")
        for text in ["", "km", "5", "5 elma", "5 km kg", "abc 5 km", "--5 km", "5 usd elma"] { XCTAssertNil(parse(text), text) }
        XCTAssertNil(answer("0 km/L L/100 km")) // endless litres
        let start = Date(); XCTAssertNil(parse("5 " + String(repeating: "elma ", count: 20_000))); XCTAssertLessThan(Date().timeIntervalSince(start), 1, "a long text pasted by mistake")
    }
    func testNumbersAreReadTheWayTheLanguageWritesThem() {
        for (text, locale, value) in [("25.000", turkish, 25_000), ("0.125", turkish, 0.125), ("1.5", turkish, 1.5), ("1,234", turkish, 1.234), ("1,000", english, 1000), ("1.000", english, 1),
                                      ("-1.234.567,8", english, -1_234_567.8), ("1,00,000", english, 100_000)] { XCTAssertEqual(UnitConverter.number(text, locale: locale), value, text) }
        XCTAssertEqual(UnitConverter.parse("25.000 tl usd", rates: rates, locale: turkish)?.value, 25_000)
        for text in ["1..5", "1.2.3", "1.23,4", "1.234.56", "1,234,567.8.9"] { XCTAssertNil(UnitConverter.number(text, locale: turkish), text) }
    }
    func testCurrencies() throws {
        XCTAssertEqual(try XCTUnwrap(answer("100 usd try", rates: rates)), 4000, accuracy: 1e-6); XCTAssertEqual(try XCTUnwrap(answer("$100 tl", rates: rates)), 4000, accuracy: 1e-6)
        XCTAssertEqual(try XCTUnwrap(answer("₺48 euro", rates: rates)), 1, accuracy: 1e-9)
        let waiting = try XCTUnwrap(parse("100 usd try")); XCTAssertEqual(waiting.from.quantity, .currency)
        XCTAssertEqual(parse("100 pounds euros")?.from.symbol, "GBP"); XCTAssertEqual(parse("100 pounds kg")?.from.symbol, "lb"); XCTAssertNil(parse("100 bgn eur"), "the bank has no rate for it any more")
        XCTAssertEqual(UnitConverter.results(try XCTUnwrap(parse("10 eur", rates: rates)), rates: rates).map(\.unit.symbol), ["TRY", "USD"])
    }
    func testEveryNameLeadsToItsOwnUnit() {
        for unit in UnitConverter.units {
            XCTAssertEqual(UnitConverter.unit(unit.symbol), unit)
            for name in unit.names where !["derece", "nm"].contains(name) { XCTAssertEqual(UnitConverter.unit(name), unit, "\(name) → \(UnitConverter.unit(name)?.symbol ?? "nil") instead of \(unit.symbol)") }
        }
    }
    func testRatesFromTheBank() throws {
        let xml = "<?xml version=\"1.0\"?><gesmes:Envelope xmlns:gesmes=\"g\"><Cube><Cube time='2026-12-24'><Cube currency='USD' rate='1.17'/><Cube currency='TRY' rate='50.1'/><Cube currency='BAD' rate='-1'/></Cube></Cube></gesmes:Envelope>"
        let rates = try XCTUnwrap(ExchangeRates(xml: Data(xml.utf8))); XCTAssertEqual(rates.day, "2026-12-24"); XCTAssertEqual(rates.perEuro, ["USD": 1.17, "TRY": 50.1, "EUR": 1])
        XCTAssertNil(ExchangeRates(xml: Data("<html>".utf8))); XCTAssertNil(ExchangeRates(xml: Data()))
    }
    func testFormatting() {
        XCTAssertEqual(UnitConverter.format(1234.5, locale: turkish), "1.234,5"); XCTAssertEqual(UnitConverter.format(4000, currency: true, locale: english), "4,000.00"); XCTAssertEqual(UnitConverter.format(0, locale: english), "0")
        XCTAssertTrue(UnitConverter.format(1e15, locale: english).contains("E")); XCTAssertEqual(UnitConverter.format(12_345_678.9, locale: english), "12,345,678.9")
        for (value, text) in [(123_456.78, "123,456.78"), (100_000.25, "100,000.25"), (1609.344, "1,609.344"), (1234.5678, "1,234.5678"), (328_083.98950131, "328,083.99"), (3.10685596119, "3.106856")] {
            XCTAssertEqual(UnitConverter.format(value, locale: english), text)
        }
        for (value, text) in [(0.0199601, "0.01996"), (0.00068824, "0.0006882"), (-0.5, "-0.50"), (0, "0.00"), (1234.5, "1,234.50")] { XCTAssertEqual(UnitConverter.format(value, currency: true, locale: english), text) }
        XCTAssertEqual(answer("-459.67 F K"), 0); XCTAssertEqual(answer("32 F C"), 0)
    }
}

final class ClipboardStoreTests: XCTestCase {
    private var folder: URL!
    override func setUp() { folder = FileManager.default.temporaryDirectory.appendingPathComponent("clip-" + UUID().uuidString) }
    override func tearDown() { try? FileManager.default.removeItem(at: folder) }
    private func text(_ text: String, _ date: Date = Date()) -> ClipboardItem { ClipboardItem(content: .text(text), date: date) }

    func testRepeatedCopiesMoveUpAndKeepTheirStar() throws {
        let store = ClipboardStore(folder: folder); store.add(text("a")); store.add(text("b"))
        store.toggleFavorite(try XCTUnwrap(store.items.last).id); store.add(text("a"))
        XCTAssertEqual(store.items.map(\.searchText), ["a", "b"]); XCTAssertEqual(store.items.map(\.favorite), [true, false])
        store.clear(); XCTAssertEqual(store.items.map(\.searchText), ["a"]); XCTAssertEqual(ClipboardStore(folder: folder).items, store.items)
    }
    func testImagesHaveFilesOnlyThisUserCanReadAndLoseThemWithTheItem() throws {
        let store = ClipboardStore(folder: folder), data = Data([1, 2, 3])
        XCTAssertTrue(store.add(ClipboardItem(content: .image(file: "", width: 2, height: 2)), image: data)); XCTAssertTrue(store.add(ClipboardItem(content: .image(file: "", width: 2, height: 2)), image: data))
        XCTAssertEqual(store.items.count, 1); XCTAssertEqual(store.image(store.items[0]), data)
        let files = try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil); XCTAssertEqual(files.count, 2)
        for file in files { XCTAssertEqual(try FileManager.default.attributesOfItem(atPath: file.path)[.posixPermissions] as? Int, 0o600) }
        XCTAssertEqual(try FileManager.default.attributesOfItem(atPath: folder.path)[.posixPermissions] as? Int, 0o700)
        store.remove(store.items[0].id); XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: folder.path), ["index.json"])
    }
    func testLimits() {
        let store = ClipboardStore(folder: folder), old = Date().addingTimeInterval(-40 * 86400)
        XCTAssertFalse(store.add(text(""))); XCTAssertFalse(store.add(text(String(repeating: "x", count: ClipboardStore.maximumText + 1)))); XCTAssertFalse(store.add(ClipboardItem(content: .files([]))))
        store.add(text("star", old)); store.toggleFavorite(store.items[0].id); store.add(text("old", old)); store.add(text("new")); store.prune(days: 30)
        XCTAssertEqual(store.items.map(\.searchText), ["new", "star"])
        for index in 0..<(ClipboardStore.maximumItems + 5) { store.add(text("\(index)")) }
        XCTAssertEqual(store.items.count, ClipboardStore.maximumItems + 1); XCTAssertEqual(store.items.last?.searchText, "star")
    }
    func testSecretsAreRecognised() { XCTAssertTrue(ClipboardStore.isPrivate(types: ["public.utf8-plain-text", "org.nspasteboard.ConcealedType"])); XCTAssertFalse(ClipboardStore.isPrivate(types: ["public.utf8-plain-text"])) }
    func testADamagedIndexStartsEmpty() throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true); try Data("{".utf8).write(to: folder.appendingPathComponent("index.json"))
        let store = ClipboardStore(folder: folder); XCTAssertEqual(store.items, []); XCTAssertTrue(store.add(text("a")))
    }
    func testPicturesOfADamagedIndexAreDeleted() throws {
        let before = ClipboardStore(folder: folder); for size in 1...3 { before.add(ClipboardItem(content: .image(file: "", width: size, height: 1)), image: Data(count: size)) }
        func pictures() throws -> Int { try FileManager.default.contentsOfDirectory(atPath: folder.path).filter { $0.hasSuffix(".png") }.count }
        before.prune(days: 30); XCTAssertEqual(try pictures(), 3); try Data("{".utf8).write(to: folder.appendingPathComponent("index.json"))
        let store = ClipboardStore(folder: folder); store.add(ClipboardItem(content: .image(file: "", width: 9, height: 1)), image: Data(count: 9)); store.prune(days: 30)
        XCTAssertEqual(try pictures(), 1); XCTAssertNotNil(store.image(store.items[0]))
    }
    func testPicturesStayWhenTheIndexCannotBeRead() throws {
        let before = ClipboardStore(folder: folder), index = folder.appendingPathComponent("index.json"); before.add(ClipboardItem(content: .image(file: "", width: 1, height: 1)), image: Data([1]))
        try FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: index.path); let store = ClipboardStore(folder: folder); XCTAssertEqual(store.items, []); store.prune(days: 30)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: index.path); let after = ClipboardStore(folder: folder); XCTAssertNotNil(after.items.first.flatMap(after.image))
    }
    func testALatePictureGoesBelowWhatWasCopiedSince() {
        let store = ClipboardStore(folder: folder), now = Date(); func picture(_ age: Double) -> ClipboardItem { ClipboardItem(content: .image(file: "", width: 1, height: 1), date: now - age) }
        store.add(text("a", now - 3)); store.add(text("b", now - 1)); store.add(picture(2), image: Data([1])); XCTAssertEqual(store.items.map(\.searchText), ["b", "", "a"])
        store.add(picture(5), image: Data([1])); XCTAssertEqual(store.items.map(\.searchText), ["b", "", "a"], "copied twice, the first one ready last")
        store.add(text("wrong clock", now + 7200)); store.add(text("d")); XCTAssertEqual(store.items.first?.searchText, "d")
    }
}

final class SystemStatsTests: XCTestCase {
    func testLoadAndTrafficBetweenTwoReadings() {
        XCTAssertEqual(CPUTicks(busy: 150, total: 300).load(since: CPUTicks(busy: 100, total: 200)), 0.5); XCTAssertEqual(CPUTicks(busy: 1, total: 1).load(since: CPUTicks(busy: 5, total: 5)), 0)
        let before = ["en0": NetworkTotals(received: 100, sent: 50), "en7": NetworkTotals(received: 900, sent: 900)]
        let after = ["en0": NetworkTotals(received: 160, sent: 50), "en7": NetworkTotals(received: 5, sent: 5), "en9": NetworkTotals(received: 1 << 40, sent: 1)]
        XCTAssertEqual(NetworkTotals.added(after, since: before), NetworkTotals(received: 60, sent: 0))
        XCTAssertTrue(NetworkTotals.isCounted("en0")); XCTAssertFalse(NetworkTotals.isCounted("utun3")); XCTAssertFalse(NetworkTotals.isCounted("bridge0"))
    }
    func testTheDiaryKeepsAMonth() {
        var diary = NetworkDiary(); let day = Date(timeIntervalSince1970: 1_800_000_000)
        diary.add(NetworkTotals(), on: day); XCTAssertTrue(diary.recent.isEmpty)
        for index in 0..<40 { diary.add(NetworkTotals(received: 1, sent: 2), on: day.addingTimeInterval(Double(index) * 86400)) }
        diary.add(NetworkTotals(received: 4, sent: 0), on: day.addingTimeInterval(39 * 86400))
        XCTAssertEqual(diary.recent.count, 31); XCTAssertEqual(diary.recent.first?.totals, NetworkTotals(received: 5, sent: 2))
    }
    func testTheDiaryUsesTheSameCalendarEverywhere() throws {
        let noon = Date(timeIntervalSince1970: 1_798_200_000)
        for (region, zone, day) in [(Calendar.Identifier.gregorian, "GMT", "2026-12-25"), (.buddhist, "GMT", "2026-12-25"), (.islamicUmmAlQura, "GMT", "2026-12-25"), (.japanese, "Pacific/Auckland", "2026-12-26")] {
            var calendar = Calendar(identifier: region); calendar.timeZone = try XCTUnwrap(TimeZone(identifier: zone)); XCTAssertEqual(NetworkDiary.key(noon, calendar: calendar), day, "\(region)")
        }
    }
    func testHelpersCountForTheirApp() {
        let sizes: [pid_t: Int64] = [1: 10, 2: 20, 3: 40, 4: 80, 5: 160, 6: 320]
        let programs: [ProcessMemory.Program] = [(1, "/A.app/Contents/MacOS/A", 1), (3, "/A.app/Contents/Frameworks/Helper", 2), (4, "/A.app2/x", nil), (2, "/B.app/B", 1), (5, "/System/WebKit.framework/WebContent", 2), (6, "/usr/libexec/x", 6)]
        XCTAssertEqual(ProcessMemory.sum([(1, "/A.app"), (2, "/B.app"), (9, "/C.app")], programs: programs, footprint: { sizes[$0] }), [50, 180, nil])
    }
    func testAStuckReceiveCounterIsNoticed() {
        XCTAssertFalse(NetworkTotals.countsReceived(["en0": NetworkTotals(received: 1024, sent: 1_500_000_000)])); XCTAssertTrue(NetworkTotals.countsReceived(["en0": NetworkTotals(received: 0, sent: 1000)]))
        XCTAssertFalse(NetworkTotals.countsReceived(["en0": NetworkTotals(received: 1024, sent: 2_000_000)]), "soon after the start of the Mac")
        XCTAssertTrue(NetworkTotals.countsReceived(["en0": NetworkTotals(received: 90_000_000, sent: 1_500_000_000)]))
    }
    func testPowerReports() {
        XCTAssertEqual(PowerModeReport.lowPowerOnBattery("Battery Power:\n sleep 1\n powermode            1\nAC Power:\n powermode 0"), true)
        XCTAssertEqual(PowerModeReport.lowPowerOnBattery("AC Power:\n lowpowermode 1\nBattery Power:\n lowpowermode 0"), false); XCTAssertNil(PowerModeReport.lowPowerOnBattery("AC Power:\n powermode 1"))
    }
    /// Read only; this Mac answers with sensible numbers.
    func testThisMac() throws {
        let memory = try XCTUnwrap(MemoryUsage.now()); XCTAssertGreaterThan(memory.used, 1 << 28); XCTAssertLessThanOrEqual(memory.used, memory.total)
        XCTAssertGreaterThan(try XCTUnwrap(CPUTicks.now()).total, 0); XCTAssertNotNil(NetworkTotals.now()); XCTAssertGreaterThan(try XCTUnwrap(ProcessMemory.footprint(getpid())), 1 << 20)
    }
}

final class CapturePlanTests: XCTestCase {
    func testScreencaptureArguments() {
        XCTAssertEqual(ScreenshotPlan.arguments(.area, format: .png, delay: 5, toClipboard: false, shadow: true, files: ["/a.png"]), ["-t", "png", "-i", "-s", "/a.png"])
        XCTAssertEqual(ScreenshotPlan.arguments(.window, format: .jpg, delay: 0, toClipboard: true, shadow: false, files: []), ["-t", "jpg", "-i", "-w", "-o", "-c"])
        XCTAssertEqual(ScreenshotPlan.arguments(.screens(2), format: .pdf, delay: 90, toClipboard: false, shadow: true, files: ["/a", "/b"]), ["-t", "pdf", "-T", "60", "/a", "/b"])
    }
    func testFileNamesAreFree() {
        let folder = URL(fileURLWithPath: "/x"), first = ScreenshotPlan.freeURL(in: folder, name: "a/b", date: Date(timeIntervalSince1970: 0), extension: "png", exists: { _ in false })
        XCTAssertTrue(first.lastPathComponent.hasPrefix("a-b 19")); XCTAssertEqual(first.pathComponents.count, 3)
        let second = ScreenshotPlan.freeURL(in: folder, name: "a/b", date: Date(timeIntervalSince1970: 0), extension: "png", reserved: [first.path], exists: { _ in false }); XCTAssertTrue(second.lastPathComponent.hasSuffix(" 2.png"))
    }
    func testGIFPlans() {
        let plan = GIFPlan(start: 1, end: 3, framesPerSecond: 10, duration: 60); XCTAssertEqual(plan.times.count, 20); XCTAssertEqual(plan.times.first, 1); XCTAssertEqual(plan.delay, 0.1)
        XCTAssertEqual(GIFPlan(start: 5, end: 1, framesPerSecond: 0, duration: 2).times, [2]); XCTAssertEqual(GIFPlan(start: 0, end: 9999, framesPerSecond: 50, duration: 9999).times.count, GIFPlan.maximumFrames)
        XCTAssertEqual(GIFPlan.size(width: 640, source: CGSize(width: 1920, height: 1080)), CGSize(width: 640, height: 360)); XCTAssertEqual(GIFPlan.size(width: 640, source: CGSize(width: 320, height: 200)), CGSize(width: 320, height: 200))
    }
    func testDisplayModesAreListedOnce() {
        let plain = DisplayChoice(width: 1920, height: 1080, pixelWidth: 1920, refresh: 120), sharp = DisplayChoice(width: 1920, height: 1080, pixelWidth: 3840, refresh: 60), small = DisplayChoice(width: 1280, height: 720, pixelWidth: 1280, refresh: 60)
        XCTAssertEqual(DisplayChoice.distinct([plain, small, sharp], current: nil).map(\.index), [2, 1]); XCTAssertEqual(DisplayChoice.distinct([plain, small, sharp], current: plain).map(\.index), [0, 1])
        XCTAssertTrue(DisplayChoice.distinct([DisplayChoice(width: 320, height: 200, pixelWidth: 320, refresh: 60)], current: nil).isEmpty)
    }
}

final class ToolboxCaptureRegressionTests: XCTestCase {
    /// cap-1: a screen that has gone since the page opened gives way to the main one, or to the only one left.
    func testAGoneScreenGivesWayToOneThatIsThere() {
        XCTAssertEqual(RecordPlan.display(2, among: [1, 2], main: 1), 2)
        XCTAssertEqual(RecordPlan.display(2, among: [1], main: 1), 1)
        XCTAssertEqual(RecordPlan.display(1, among: [3], main: 3), 3)
        XCTAssertEqual(RecordPlan.display(1, among: [4, 3], main: 9), 4)
        XCTAssertNil(RecordPlan.display(1, among: [], main: 1))
    }
}

final class ToolboxSettingsTests: XCTestCase {
    func testABrokenFieldFallsBackAlone() throws {
        let json = #"{"favorites":["timer","timer","checksum"],"workMinutes":"viel","restMinutes":7,"gifWidth":999999,"captureFolder":"relativ","focusDim":7,"clipboardDays":0,"sleepMinutes":0}"#
        let settings = try JSONDecoder().decode(ToolboxSettings.self, from: Data(json.utf8))
        XCTAssertEqual(settings.favorites, [.timer, .checksum]); XCTAssertEqual(settings.workMinutes, 50); XCTAssertEqual(settings.restMinutes, 7); XCTAssertEqual(settings.gifWidth, 1920)
        XCTAssertEqual(settings.captureFolder, ""); XCTAssertEqual(settings.focusDim, 0.9); XCTAssertEqual(settings.clipboardDays, 1); XCTAssertEqual(settings.sleepMinutes, 1)
    }
    func testEverythingSurvivesStoring() throws {
        var settings = ToolboxSettings()
        settings.favorites = [.checksum]; settings.readouts = [.cpu, .clock]; settings.alarms = [Alarm()]; settings.stopwatch.start(at: Date(timeIntervalSince1970: 5)); settings.timer = Countdown(duration: 90); settings.timerSound = "Ping"
        settings.dates = [DateCountdown(name: "a", date: Date(timeIntervalSince1970: 9))]; settings.clocks = [WorldClock(zone: "Asia/Tokyo")]; settings.workMinutes = 25; settings.restMinutes = 5; settings.launchSets = [LaunchSet(name: "a", items: ["/b"])]; settings.pageWidth = 390
        settings.clipboardEnabled = true; settings.clipboardDays = 3; settings.clipboardExcluded = ["x"]; settings.clipboardShortcut = true; settings.doNotSleepMinutes = 30; settings.focusDim = 0.3; settings.focusOnShortcut = "on"; settings.focusOffShortcut = "off"
        settings.presentationAutomatic = true; settings.presentationHidesDesktop = false; settings.presentationSilences = false; settings.presentationSet = [.hideDesktop]; settings.silenced = true; settings.desktopHidden = true; settings.airplaneBluetooth = false; settings.airplaneSaved = ["wifi": true]; settings.windowShortcuts = true; settings.windowSnapping = true
        settings.climateMenuShortcut = Shortcut(keyCode: 17, modifiers: 4096 | 2048, label: "⌃ ⌥ T"); settings.climatePageShortcut = Shortcut(keyCode: 3, modifiers: 4096 | 2048, label: "⌃ ⌥ F")
        settings.ejectNetwork = true; settings.captureFolder = "/tmp"; settings.captureFormat = .pdf; settings.captureDelay = 4; settings.captureToClipboard = true; settings.captureShadow = false; settings.recordMicrophone = true; settings.recordSystemAudio = false; settings.recordClicks = true
        settings.breaks = BreakPlan(workMinutes: 25, restMinutes: 5, now: Date(timeIntervalSince1970: 5)); settings.sleepMinutes = 45; settings.sleepAction = .lock
        settings.gifWidth = 320; settings.gifFrames = 10; settings.gifLoops = false; settings.network.add(NetworkTotals(received: 1, sent: 1)); settings.networkTracking = true; settings.rates = ExchangeRates(day: "d", perEuro: ["USD": 1])
        XCTAssertEqual(try JSONDecoder().decode(ToolboxSettings.self, from: JSONEncoder().encode(settings)), settings)
        // A field added later without a line in the decoder would be lost silently.
        let changed = Mirror(reflecting: settings).children, plain = Mirror(reflecting: ToolboxSettings()).children
        for (a, b) in zip(changed, plain) { XCTAssertNotEqual(String(describing: a.value), String(describing: b.value), "\(a.label ?? "") is not covered by this test") }
    }
    func testAPageHasOneOfTheWidthsOnOffer() throws {
        for (stored, width) in ["390": 390, "5": 1280, "\"a\"": 1280] { XCTAssertEqual(try JSONDecoder().decode(ToolboxSettings.self, from: Data("{\"pageWidth\":\(stored)}".utf8)).pageWidth, width) }
    }
    func testLaunchItemsCannotRunCommands() {
        XCTAssertEqual(LaunchSet.item(typed: "example.com/a"), "https://example.com/a"); XCTAssertEqual(LaunchSet.item(typed: " https://a.de "), "https://a.de"); XCTAssertEqual(LaunchSet.item(typed: "~/x"), NSHomeDirectory() + "/x")
        for bad in ["", "elma", "javascript:alert(1)", "file:///etc", "ssh://a.b", "a b.com"] { XCTAssertNil(LaunchSet.item(typed: bad), bad) }
        XCTAssertNil(LaunchSet.url("x-apple.systempreferences:a")); XCTAssertEqual(LaunchSet.url("/Applications/A.app")?.isFileURL, true)
    }
    func testTypedAddresses() {
        for (typed, item) in ["localhost:3000": "http://localhost:3000", "192.168.1.1:8080/a?b=c:d": "http://192.168.1.1:8080/a?b=c:d", "ornek.com:8080/panel": "https://ornek.com:8080/panel", "ornek.com/@biri": "https://ornek.com/@biri",
                              "info@ornek.com": "mailto:info@ornek.com", "mailto:a@b.de": "mailto:a@b.de", "http://intranet": "http://intranet", "müller.de": "https://müller.de", "~": NSHomeDirectory()] { XCTAssertEqual(LaunchSet.item(typed: typed), item) }
        for bad in ["~yok", "http://", "https://...", "mailto:", "mailto:biri", "...", "3.5", "192.168.1.999", "ornek.com:", "ornek.com:99999", "ornek.com:a", "biri:gizli@ornek.com", "@ornek.com", "a@b@ornek.com", "biri@ornek.com/a",
                    "com.example.app://a", "localhost:3000 a", "tel:112", "data:text/html,a.b"] { XCTAssertNil(LaunchSet.item(typed: bad), bad) }
    }
}
