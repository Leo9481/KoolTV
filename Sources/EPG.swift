import Foundation
import SwiftUI
import zlib

struct EPGProgram: Equatable {
    let title: String
    let start: Date
    let stop: Date

    func progress(at now: Date = Date()) -> Double {
        let total = stop.timeIntervalSince(start)
        guard total > 0 else { return 0 }
        return min(1, max(0, now.timeIntervalSince(start) / total))
    }

    var timeRange: String {
        "\(Self.timeFormatter.string(from: start)) – \(Self.timeFormatter.string(from: stop))"
    }

    private static let timeFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "HH:mm"
        return f
    }()
}

struct EPGNowNext: Equatable {
    let now: EPGProgram
    let next: EPGProgram?
}

enum EPG {
    static let maxCompressedBytes = 32_000_000
    static let maxDecompressedBytes = 80_000_000

    /// Normalizes channel names purely for EPG lookup so stream variants like
    /// "20 MEDIASET (6)" and "20 MEDIASET (7)" both match the same guide entry
    /// without renaming the visible channel title.
    static func normalize(_ raw: String) -> String {
        var s = raw.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: Locale(identifier: "en_US_POSIX"))
        // Strip parenthesized/bracketed tags like (6), (7), [HD], (IT)
        s = s.replacingOccurrences(of: #"\s*[\(\[][^\)\]]*[\)\]]\s*"#, with: " ", options: .regularExpression)
        // Strip domain/country suffixes common in XMLTV channel IDs (e.g. ".it", ".uk")
        s = s.replacingOccurrences(of: #"\.[a-z]{2,3}$"#, with: "", options: .regularExpression)
        // Split into tokens and drop trailing quality/region tags
        let dropTokens: Set<String> = ["hd", "fhd", "uhd", "4k", "sd", "hevc", "h265", "it", "italy", "italia"]
        var tokens = s.components(separatedBy: CharacterSet.alphanumerics.inverted).filter { !$0.isEmpty }
        while let last = tokens.last, dropTokens.contains(last), tokens.count > 1 {
            tokens.removeLast()
        }
        return tokens.joined()
    }

    static func parseDate(_ raw: String) -> Date? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.count >= 14 else { return nil }
        let base = String(trimmed.prefix(14))
        guard let year = Int(base.prefix(4)),
              let month = Int(base.dropFirst(4).prefix(2)),
              let day = Int(base.dropFirst(6).prefix(2)),
              let hour = Int(base.dropFirst(8).prefix(2)),
              let minute = Int(base.dropFirst(10).prefix(2)),
              let second = Int(base.dropFirst(12).prefix(2)) else { return nil }

        var offsetSeconds = 0
        let rest = trimmed.dropFirst(14).trimmingCharacters(in: .whitespaces)
        if rest.count >= 5, (rest.first == "+" || rest.first == "-") {
            let sign = rest.first == "-" ? -1 : 1
            let digits = rest.dropFirst()
            if let tzH = Int(digits.prefix(2)), let tzM = Int(digits.dropFirst(2).prefix(2)) {
                offsetSeconds = sign * (tzH * 3600 + tzM * 60)
            }
        }

        var comps = DateComponents()
        comps.calendar = Calendar(identifier: .gregorian)
        comps.timeZone = TimeZone(secondsFromGMT: offsetSeconds)
        comps.year = year
        comps.month = month
        comps.day = day
        comps.hour = hour
        comps.minute = minute
        comps.second = second
        return comps.date
    }

    static func gunzipIfNeeded(_ data: Data) throws -> Data {
        guard data.count >= 2, data[data.startIndex] == 0x1f, data[data.startIndex + 1] == 0x8b else {
            return data
        }
        var stream = z_stream()
        let initStatus = inflateInit2_(&stream, 15 + 32, ZLIB_VERSION, Int32(MemoryLayout<z_stream>.size))
        guard initStatus == Z_OK else { throw LibraryError.invalid }
        defer { inflateEnd(&stream) }

        var output = Data()
        let chunkSize = 65_536
        var buffer = [UInt8](repeating: 0, count: chunkSize)

        let result: Int32 = data.withUnsafeBytes { rawPtr in
            guard let base = rawPtr.bindMemory(to: Bytef.self).baseAddress else { return Z_DATA_ERROR }
            stream.next_in = UnsafeMutablePointer<Bytef>(mutating: base)
            stream.avail_in = uInt(data.count)

            var status: Int32 = Z_OK
            while status == Z_OK {
                let produced: Int = buffer.withUnsafeMutableBytes { outPtr in
                    stream.next_out = outPtr.bindMemory(to: Bytef.self).baseAddress
                    stream.avail_out = uInt(chunkSize)
                    status = inflate(&stream, Z_NO_FLUSH)
                    return chunkSize - Int(stream.avail_out)
                }
                if produced > 0 {
                    if output.count + produced > maxDecompressedBytes {
                        return Z_BUF_ERROR
                    }
                    output.append(buffer, count: produced)
                }
            }
            return status
        }

        guard result == Z_STREAM_END else { throw LibraryError.invalid }
        return output
    }

    /// Parses XMLTV data and returns a lookup dictionary keyed by normalized channel name.
    /// Only keeps programmes overlapping [windowStart, windowEnd] to keep memory small on Apple TV.
    static func parseXMLTV(_ rawData: Data, now: Date = Date()) throws -> [String: [EPGProgram]] {
        let xmlData = try gunzipIfNeeded(rawData)
        let windowStart = now.addingTimeInterval(-2 * 3600)
        let windowEnd = now.addingTimeInterval(12 * 3600)

        let delegate = XMLTVParserDelegate(windowStart: windowStart, windowEnd: windowEnd)
        let parser = XMLParser(data: xmlData)
        parser.delegate = delegate
        guard parser.parse() else { throw LibraryError.invalid }

        var byName: [String: [EPGProgram]] = [:]
        for (channelID, programs) in delegate.programsByChannelID where !programs.isEmpty {
            let sorted = programs.sorted { $0.start < $1.start }
            let keys = delegate.keysByChannelID[channelID] ?? [normalize(channelID)]
            for key in keys where !key.isEmpty {
                if byName[key] == nil {
                    byName[key] = sorted
                }
            }
        }
        return byName
    }
}

private final class XMLTVParserDelegate: NSObject, XMLParserDelegate {
    let windowStart: Date
    let windowEnd: Date

    var keysByChannelID: [String: Set<String>] = [:]
    var programsByChannelID: [String: [EPGProgram]] = [:]

    private var currentChannelID: String?
    private var currentProgChannelID: String?
    private var currentProgStart: Date?
    private var currentProgStop: Date?
    private var captureText = false
    private var textBuffer = ""

    init(windowStart: Date, windowEnd: Date) {
        self.windowStart = windowStart
        self.windowEnd = windowEnd
    }

    func parser(_ parser: XMLParser, didStartElement elementName: String,
                namespaceURI: String?, qualifiedName qName: String?,
                attributes attributeDict: [String: String] = [:]) {
        switch elementName {
        case "channel":
            if let id = attributeDict["id"], !id.isEmpty {
                currentChannelID = id
                let norm = EPG.normalize(id)
                if !norm.isEmpty {
                    keysByChannelID[id, default: []].insert(norm)
                }
            }
        case "display-name":
            if currentChannelID != nil {
                captureText = true
                textBuffer = ""
            }
        case "programme":
            if let ch = attributeDict["channel"],
               let s = attributeDict["start"].flatMap(EPG.parseDate),
               let e = attributeDict["stop"].flatMap(EPG.parseDate),
               e > windowStart, s < windowEnd, e > s {
                currentProgChannelID = ch
                currentProgStart = s
                currentProgStop = e
            } else {
                currentProgChannelID = nil
            }
        case "title":
            if currentProgChannelID != nil {
                captureText = true
                textBuffer = ""
            }
        default:
            break
        }
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) {
        if captureText { textBuffer.append(string) }
    }

    func parser(_ parser: XMLParser, didEndElement elementName: String,
                namespaceURI: String?, qualifiedName qName: String?) {
        switch elementName {
        case "display-name":
            if let id = currentChannelID, captureText {
                let norm = EPG.normalize(textBuffer)
                if !norm.isEmpty { keysByChannelID[id, default: []].insert(norm) }
            }
            captureText = false
            textBuffer = ""
        case "channel":
            currentChannelID = nil
        case "title":
            if let ch = currentProgChannelID, let s = currentProgStart, let e = currentProgStop, captureText {
                let title = textBuffer.trimmingCharacters(in: .whitespacesAndNewlines)
                if !title.isEmpty {
                    programsByChannelID[ch, default: []].append(EPGProgram(title: title, start: s, stop: e))
                }
            }
            captureText = false
            textBuffer = ""
        case "programme":
            currentProgChannelID = nil
            currentProgStart = nil
            currentProgStop = nil
        default:
            break
        }
    }
}

@MainActor
final class EPGStore: ObservableObject {
    @Published private(set) var revision = 0
    @Published private(set) var status: String?
    @Published private(set) var loadedChannelCount = 0

    static let defaultItalyURL = URL(string: "https://epgshare01.online/epgshare01/epg_ripper_IT1.xml.gz")!

    private var programsByNormalizedName: [String: [EPGProgram]] = [:]
    private var lastLoadedAt: Date?
    private let defaults: UserDefaults?
    private static let urlKey = "KoolTV.epgURL"
    private static let disabledKey = "KoolTV.epgDisabled"
    private static let session = URLSession(configuration: .ephemeral)

    var savedURLString: String {
        if defaults?.bool(forKey: Self.disabledKey) == true { return "" }
        return defaults?.string(forKey: Self.urlKey) ?? Self.defaultItalyURL.absoluteString
    }

    init(defaults: UserDefaults? = nil) {
        self.defaults = defaults
    }

    func nowNext(for channel: Channel, at date: Date = Date()) -> EPGNowNext? {
        guard !programsByNormalizedName.isEmpty else { return nil }
        let key = EPG.normalize(channel.name)
        guard let list = programsByNormalizedName[key], !list.isEmpty else { return nil }
        for (idx, prog) in list.enumerated() {
            if prog.start <= date && date < prog.stop {
                let next = list.indices.contains(idx + 1) ? list[idx + 1] : nil
                return EPGNowNext(now: prog, next: next)
            }
        }
        return nil
    }

    func tick() {
        if !programsByNormalizedName.isEmpty {
            revision &+= 1
        }
    }

    func clear() {
        defaults?.removeObject(forKey: Self.urlKey)
        defaults?.set(true, forKey: Self.disabledKey)
        programsByNormalizedName = [:]
        loadedChannelCount = 0
        lastLoadedAt = nil
        status = nil
        revision &+= 1
    }

    func refreshIfConfigured(force: Bool = false) async {
        #if DEBUG
        if ProcessInfo.processInfo.arguments.contains("-KoolTVRemoteTest") { return }
        #endif
        guard defaults?.bool(forKey: Self.disabledKey) != true else { return }
        let raw = defaults?.string(forKey: Self.urlKey) ?? Self.defaultItalyURL.absoluteString
        guard let url = URL(string: raw.trimmingCharacters(in: .whitespacesAndNewlines)),
              https(url) else { return }
        if !force, let lastLoadedAt, Date().timeIntervalSince(lastLoadedAt) < 4 * 3600 {
            return
        }
        _ = await load(from: url, saveURL: false)
    }

    @discardableResult
    func load(from address: URL, saveURL: Bool = true) async -> String {
        guard https(address) else { return "Enter a valid HTTPS XMLTV URL." }
        status = "Loading TV Guide…"
        do {
            let request = URLRequest(url: address, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 30)
            let (bytes, response) = try await Self.session.bytes(for: request)
            guard let http = response as? HTTPURLResponse, https(http.url), (200..<300).contains(http.statusCode),
                  http.expectedContentLength <= Int64(EPG.maxCompressedBytes) else {
                throw LibraryError.network
            }
            var data = Data()
            if http.expectedContentLength > 0 { data.reserveCapacity(Int(http.expectedContentLength)) }
            for try await byte in bytes {
                if data.count >= EPG.maxCompressedBytes { throw LibraryError.network }
                data.append(byte)
            }
            try Task.checkCancellation()

            let parsed = try await Task.detached(priority: .userInitiated) {
                try EPG.parseXMLTV(data)
            }.value
            try Task.checkCancellation()

            programsByNormalizedName = parsed
            loadedChannelCount = parsed.count
            lastLoadedAt = Date()
            if saveURL {
                defaults?.set(false, forKey: Self.disabledKey)
                defaults?.set(address.absoluteString, forKey: Self.urlKey)
            }
            status = nil
            revision &+= 1
            return "Loaded TV Guide for \(parsed.count) channels."
        } catch {
            status = nil
            if Task.isCancelled { return "Cancelled." }
            return (error as? LibraryError)?.localizedDescription ?? "TV Guide load failed: \(error.localizedDescription)"
        }
    }
}
