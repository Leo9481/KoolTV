import XCTest
@testable import KoolTVCore

final class CoreTests: XCTestCase {
    let source = URL(string: "https://example.invalid/catalogue")!
    func feed(_ id: String, _ name: String, _ path: String) throws -> [Channel] {
        try JSONProvider.parse(Data("""
        {"version":1,"provider":"station","channels":[{"id":"\(id)","name":"\(name)","country":"IT","category":"News","stream":"https://example.invalid/\(path)"}]}
        """.utf8))
    }
    func testRefreshAndRecovery() throws {
        let first = try feed("one", "First", "old")
        var state = Library(channels: first, favorites: ["station:one"])
        try state.apply(feed("two", "First", "other"), from: source)
        XCTAssertFalse(state.channels[0].available)
        XCTAssertThrowsError(try state.apply([], from: source))
        try state.apply(feed("one", "Renamed", "new"), from: source)
        XCTAssertEqual(state.channels.count, 1)
        XCTAssertEqual(state.channels[0].url?.lastPathComponent, "new")
        XCTAssertTrue(state.channels[0].matches("NAME", country: "IT", category: "News"))
        XCTAssertFalse(state.channels[0].matches("", country: "US", category: nil))
        let encoded = try JSONEncoder().encode(state.backup)
        XCTAssertFalse(String(decoding: encoded, as: UTF8.self).contains("https"))
        var recovered = Library()
        try recovered.restore(JSONDecoder().decode(Backup.self, from: encoded), replace: true)
        XCTAssertEqual(recovered.favorites, state.favorites)
        XCTAssertFalse(recovered.channels[0].available)
        try recovered.apply(first, from: source)
        XCTAssertTrue(recovered.channels[0].available)
    }

    func testMergeAndReplace() throws {
        let a = try feed("one", "One", "1")[0], b = try feed("two", "Two", "2")[0]
        var state = Library(channels: [a,b], favorites: [a.id])
        let backup = Backup(favourites: [Bookmark(b), Bookmark(a)])
        try state.restore(backup, replace: false)
        XCTAssertEqual(state.favorites, [a.id,b.id])
        try state.restore(backup, replace: true)
        XCTAssertEqual(state.favorites, [b.id,a.id])
        XCTAssertThrowsError(try state.restore(Backup(favourites: [Bookmark(a),Bookmark(a)]), replace: true))
        XCTAssertEqual(state.favorites, [b.id,a.id])
    }
    func testMigrationRotationAndCorruption() throws {
        let id = UUID()
        let bytes = Data("""
        {"channels":[{"id":"\(id)","name":"Local","url":"https://example.invalid/live"}],"favorites":["\(id)"]}
        """.utf8)
        let old = try Library.read(bytes)
        XCTAssertEqual(old.favorites, ["manual:" + id.uuidString])
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        let disk = LibraryDisk(file: dir.appendingPathComponent("library"))
        try disk.write(old)
        try disk.write(Library())
        XCTAssertTrue(try Library.read(Data(contentsOf: disk.file)).favorites.isEmpty)
        try Data([0]).write(to: disk.file)
        XCTAssertThrowsError(try Library.read(Data(contentsOf: disk.file)))
        XCTAssertEqual(try Library.read(Data(contentsOf: disk.previous)).favorites, old.favorites)
        let bad = LibraryDisk(file: disk.file.appendingPathComponent("blocked"))
        XCTAssertThrowsError(try bad.write(old))
    }
    func testInvalidFeed() {
        XCTAssertThrowsError(try feed("invalid:id", "test", "url"))
        XCTAssertThrowsError(try JSONProvider.parse(Data(#"{"version":1,"provider":"station","channels":[]}"#.utf8)))
    }
}

extension CoreTests {
    @MainActor
    func testStoreRestartMoveRecoveryAndFailedSave() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let file = directory.appendingPathComponent("current")
        let legacy = directory.appendingPathComponent("legacy")
        let one = try feed("one", "One", "1")[0], two = try feed("two", "Two", "2")[0]
        let store = Store(file: file, legacy: legacy)
        store.add(one)
        store.add(two)
        store.toggle(one.id)
        store.toggle(two.id)
        store.move(two.id, -1)
        XCTAssertEqual(Store(file: file, legacy: legacy).library.favorites, [two.id, one.id])
        try Data([0]).write(to: file)
        let recovered = Store(file: file, legacy: legacy)
        XCTAssertEqual(recovered.library.favorites, [one.id, two.id])
        XCTAssertNotNil(recovered.error)
        let blocked = Store(file: file.appendingPathComponent("child"), legacy: legacy)
        blocked.add(one)
        XCTAssertNotNil(blocked.error)
        XCTAssertTrue(blocked.library.channels.isEmpty)
    }
}

extension CoreTests {
    func testKoolLivePaginationAndResolver() async throws {
        var calls: [URL] = []
        let channels = try await KoolLive.load { url in
            calls.append(url)
            let first = calls.count == 1
            let id = first ? "17" : "19"
            let item = #"{"id":"\#(id)","name":"Fixture","type":"live","tags":["Italy"],"url":"https://kool.to/live/play/\#(id)"}"#
            let cursor = first ? #","nextCursor":"page2""# : ""
            return Data(#"{"items":[\#(item)]\#(cursor)}"#.utf8)
        }
        XCTAssertEqual(calls.last?.query, "cursor=page2")
        XCTAssertEqual(channels.map(\.id), ["kool-live:17", "kool-live:19"])
        XCTAssertEqual(channels.first?.country, "Italy")
        XCTAssertNil(channels.first?.url)
        XCTAssertTrue(KoolLive.isResolver(try XCTUnwrap(channels.first?.resolver)))
    }

    func testKoolLiveSkipsMalformedItems() async throws {
        let channels = try await KoolLive.load { _ in
            Data(#"""
            {"items":[
                {"id":"bad:id","name":"Bad","type":"live","url":"https://kool.to/live/play/1"},
                {"id":"2","name":"WrongHost","type":"live","url":"https://example.invalid/live/play/2"},
                {"id":"17","name":"  Valid  ","type":"live","tags":["Germany"],"url":"https://kool.to/live/play/17"}
            ]}
            """#.utf8)
        }
        XCTAssertEqual(channels.map(\.id), ["kool-live:17"])
        XCTAssertEqual(channels.first?.name, "Valid")
    }

    @MainActor
    func testStoreStartFreshPreservesCorruptedFile() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let file = directory.appendingPathComponent("library.json")
        let legacy = directory.appendingPathComponent("legacy.json")
        let damaged = Data("corrupted-bytes".utf8)
        try damaged.write(to: file)

        let store = Store(file: file, legacy: legacy)
        XCTAssertTrue(store.needsRecovery)
        XCTAssertTrue(store.reset())
        XCTAssertFalse(store.needsRecovery)
        XCTAssertEqual(try Data(contentsOf: file.appendingPathExtension("corrupted")), damaged)

        let one = try feed("one", "One", "1")[0]
        store.add(one)
        XCTAssertNil(store.error)
        XCTAssertEqual(store.library.channels.map(\.id), [one.id])
        XCTAssertEqual(store.countries, ["IT"])
        XCTAssertEqual(store.categories, ["News"])
    }

    @MainActor
    func testFavouritesSurviveCachePurgeViaUserDefaults() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let file = directory.appendingPathComponent("library.json")
        let legacy = directory.appendingPathComponent("legacy.json")
        let suite = "KoolTVTest." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }

        let store1 = Store(file: file, legacy: legacy, defaults: defaults)
        let one = try feed("one", "One", "1")[0]
        let two = try feed("two", "Two", "2")[0]
        store1.add(one)
        store1.add(two)
        store1.toggle(two.id)
        store1.toggle(one.id)
        XCTAssertEqual(store1.library.favorites, [two.id, one.id])

        // Simulate tvOS purging Library/Caches on update
        try FileManager.default.removeItem(at: directory)

        let store2 = Store(file: file, legacy: legacy, defaults: defaults)
        XCTAssertEqual(store2.library.favorites, [two.id, one.id])
        XCTAssertEqual(store2.favoriteSet, Set([two.id, one.id]))
    }

    func testEPGNormalizationAndXMLTVParsing() throws {
        XCTAssertEqual(EPG.normalize("20 MEDIASET (6)"), "20mediaset")
        XCTAssertEqual(EPG.normalize("20 MEDIASET (7)"), "20mediaset")
        XCTAssertEqual(EPG.normalize("27 TWENTY SEVEN (7)"), "27twentyseven")
        XCTAssertEqual(EPG.normalize("27 TWENTYSEVEN (6)"), "27twentyseven")
        XCTAssertEqual(EPG.normalize("SKY SPORT UNO HD (6)"), "skysportuno")

        let xml = Data("""
        <?xml version="1.0" encoding="UTF-8"?>
        <tv>
          <channel id="20Mediaset.it">
            <display-name>20 Mediaset</display-name>
          </channel>
          <programme start="20261207200000 +0000" stop="20261207210000 +0000" channel="20Mediaset.it">
            <title>Chicago Med</title>
          </programme>
          <programme start="20261207210000 +0000" stop="20261207220000 +0000" channel="20Mediaset.it">
            <title>Law &amp; Order</title>
          </programme>
        </tv>
        """.utf8)

        let now = try XCTUnwrap(EPG.parseDate("20261207203000 +0000"))
        let guide = try EPG.parseXMLTV(xml, now: now)
        let progs = try XCTUnwrap(guide[EPG.normalize("20 MEDIASET (6)")])
        XCTAssertEqual(progs.count, 2)
        XCTAssertEqual(progs[0].title, "Chicago Med")
        XCTAssertEqual(progs[0].progress(at: now), 0.5, accuracy: 0.01)
        XCTAssertEqual(guide[EPG.normalize("20 MEDIASET (7)")]?.first?.title, "Chicago Med")
    }
}
