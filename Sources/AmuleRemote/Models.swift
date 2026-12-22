import Foundation
import SwiftUI

// MARK: - Helpers

func formatBytes(_ v: UInt64) -> String {
    ByteCountFormatter.string(fromByteCount: Int64(v), countStyle: .binary)
}

func formatSpeed(_ bytesPerSec: Double) -> String {
    if bytesPerSec <= 0 { return "—" }
    return ByteCountFormatter.string(fromByteCount: Int64(bytesPerSec), countStyle: .binary) + "/s"
}

func ipString(_ ip: UInt32) -> String {
    "\((ip >> 24) & 0xFF).\((ip >> 16) & 0xFF).\((ip >> 8) & 0xFF).\(ip & 0xFF)"
}

func hexString(_ data: Data) -> String {
    data.map { String(format: "%02X", $0) }.joined()
}

func dataFromHex(_ s: String) -> Data? {
    guard s.count % 2 == 0 else { return nil }
    var out = Data(capacity: s.count / 2)
    var idx = s.startIndex
    while idx < s.endIndex {
        let next = s.index(idx, offsetBy: 2)
        guard let b = UInt8(s[idx..<next], radix: 16) else { return nil }
        out.append(b)
        idx = next
    }
    return out
}

// MARK: - Priorities

enum FilePriority: UInt8, CaseIterable, Identifiable {
    case low = 0
    case normal = 1
    case high = 2
    case veryHigh = 3
    case veryLow = 4
    case auto = 5
    case powershare = 6

    var id: UInt8 { rawValue }

    var label: String {
        switch self {
        case .low: return String(localized: "Bassa")
        case .normal: return String(localized: "Normale")
        case .high: return String(localized: "Alta")
        case .veryHigh: return "Release"
        case .veryLow: return String(localized: "Molto bassa")
        case .auto: return String(localized: "Automatica")
        case .powershare: return "PowerShare"
        }
    }

    /// EC reports current priority +10 when auto-priority is active.
    static func describe(_ raw: UInt64) -> String {
        let auto = raw >= 10
        let base = auto ? raw - 10 : raw
        let name = FilePriority(rawValue: UInt8(min(base, 6)))?.label ?? "?"
        return auto ? "Auto (\(name.lowercased()))" : name
    }
}

// MARK: - Downloads

enum PartFileStatus: UInt64 {
    case ready = 0
    case empty = 1
    case waitingForHash = 2
    case hashing = 3
    case error = 4
    case insufficient = 5
    case unknown = 6
    case paused = 7
    case completing = 8
    case complete = 9

    var label: String {
        switch self {
        case .ready: return "In download"
        case .empty: return "Vuoto"
        case .waitingForHash: return "In attesa di hash"
        case .hashing: return "Hashing"
        case .error: return "Errore"
        case .insufficient: return "Spazio insufficiente"
        case .unknown: return "Sconosciuto"
        case .paused: return "In pausa"
        case .completing: return "Completamento…"
        case .complete: return "Completato"
        }
    }
}

struct DownloadItem: Identifiable, Hashable, Codable {
    var hash: Data
    var name: String
    var sizeFull: UInt64
    var sizeDone: UInt64
    var sizeXfer: UInt64
    var speed: Double
    var status: UInt64
    /// Progressive NNN.part number: higher = added more recently.
    var partmetID: UInt64
    var stopped: Bool
    var priority: UInt64
    var sources: UInt64
    var sourcesXfer: UInt64
    var sourcesA4AF: UInt64
    var sourcesNotCurrent: UInt64
    var category: UInt64
    var ed2kLink: String
    var lastSeenComplete: UInt64
    /// When this file was first seen in the download queue by the app
    /// (amuled doesn't expose the real start date via EC). Set by AppState.
    var firstSeen: Date? = nil

    var id: Data { hash }

    /// Giorni da quando il file è in download (0 = oggi).
    var ageDays: Int {
        guard let firstSeen else { return 0 }
        return max(0, Calendar.current.dateComponents([.day], from: firstSeen, to: Date()).day ?? 0)
    }

    /// Etichetta dell'età del download: "oggi", "1 giorno", "N giorni", "—".
    var ageText: String {
        guard firstSeen != nil else { return "—" }
        let d = ageDays
        if d <= 0 { return String(localized: "oggi") }
        return d == 1 ? String(localized: "1 giorno") : String(localized: "\(d) giorni")
    }

    var progress: Double {
        sizeFull > 0 ? Double(sizeDone) / Double(sizeFull) : 0
    }

    var statusLabel: String {
        if stopped { return "Fermato" }
        let st = PartFileStatus(rawValue: status)?.label ?? "Sconosciuto"
        if status == 0 && speed <= 0 { return "In attesa" }
        return st
    }

    var isPaused: Bool { status == PartFileStatus.paused.rawValue || stopped }
    var isComplete: Bool { status == PartFileStatus.complete.rawValue }

    /// Estimated seconds remaining, or nil when not downloading.
    var etaSeconds: Double? {
        guard speed > 0, sizeFull > sizeDone else { return nil }
        return Double(sizeFull - sizeDone) / speed
    }

    var etaLabel: String {
        guard let eta = etaSeconds else { return isComplete ? "" : "∞" }
        let f = DateComponentsFormatter()
        f.allowedUnits = eta >= 3600 ? [.hour, .minute] : [.minute, .second]
        f.unitsStyle = .abbreviated
        return f.string(from: eta) ?? "—"
    }

    // Resilient decoding: any field added in a later app version may be missing
    // from data saved by an older version. Decode every field with a default so
    // the persisted history survives schema changes instead of failing wholesale
    // (which would silently wipe the "already downloaded" history).
    enum CodingKeys: String, CodingKey {
        case hash, name, sizeFull, sizeDone, sizeXfer, speed, status, partmetID
        case stopped, priority, sources, sourcesXfer, sourcesA4AF, sourcesNotCurrent
        case category, ed2kLink, lastSeenComplete, firstSeen
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        hash = try c.decode(Data.self, forKey: .hash)
        name = (try? c.decode(String.self, forKey: .name)) ?? "?"
        sizeFull = (try? c.decode(UInt64.self, forKey: .sizeFull)) ?? 0
        sizeDone = (try? c.decode(UInt64.self, forKey: .sizeDone)) ?? 0
        sizeXfer = (try? c.decode(UInt64.self, forKey: .sizeXfer)) ?? 0
        speed = (try? c.decode(Double.self, forKey: .speed)) ?? 0
        status = (try? c.decode(UInt64.self, forKey: .status)) ?? PartFileStatus.complete.rawValue
        partmetID = (try? c.decode(UInt64.self, forKey: .partmetID)) ?? 0
        stopped = (try? c.decode(Bool.self, forKey: .stopped)) ?? false
        priority = (try? c.decode(UInt64.self, forKey: .priority)) ?? 1
        sources = (try? c.decode(UInt64.self, forKey: .sources)) ?? 0
        sourcesXfer = (try? c.decode(UInt64.self, forKey: .sourcesXfer)) ?? 0
        sourcesA4AF = (try? c.decode(UInt64.self, forKey: .sourcesA4AF)) ?? 0
        sourcesNotCurrent = (try? c.decode(UInt64.self, forKey: .sourcesNotCurrent)) ?? 0
        category = (try? c.decode(UInt64.self, forKey: .category)) ?? 0
        ed2kLink = (try? c.decode(String.self, forKey: .ed2kLink)) ?? ""
        lastSeenComplete = (try? c.decode(UInt64.self, forKey: .lastSeenComplete)) ?? 0
        firstSeen = try? c.decodeIfPresent(Date.self, forKey: .firstSeen)
    }

    // Explicit memberwise-style initializer (an init(from:) alone would suppress
    // the synthesized one that `parse` relies on).
    init(hash: Data, name: String, sizeFull: UInt64, sizeDone: UInt64, sizeXfer: UInt64,
         speed: Double, status: UInt64, partmetID: UInt64, stopped: Bool, priority: UInt64,
         sources: UInt64, sourcesXfer: UInt64, sourcesA4AF: UInt64, sourcesNotCurrent: UInt64,
         category: UInt64, ed2kLink: String, lastSeenComplete: UInt64, firstSeen: Date? = nil) {
        self.hash = hash; self.name = name; self.sizeFull = sizeFull; self.sizeDone = sizeDone
        self.sizeXfer = sizeXfer; self.speed = speed; self.status = status; self.partmetID = partmetID
        self.stopped = stopped; self.priority = priority; self.sources = sources
        self.sourcesXfer = sourcesXfer; self.sourcesA4AF = sourcesA4AF
        self.sourcesNotCurrent = sourcesNotCurrent; self.category = category
        self.ed2kLink = ed2kLink; self.lastSeenComplete = lastSeenComplete; self.firstSeen = firstSeen
    }

    static func parse(_ tag: ECTag) -> DownloadItem? {
        var hash = tag.hashValue16
        if hash == nil { hash = tag.child(.partfileHash)?.hashValue16 }
        guard let hash else { return nil }
        return DownloadItem(
            hash: hash,
            name: tag.childString(.partfileName) ?? "?",
            sizeFull: tag.childNumber(.partfileSizeFull) ?? 0,
            sizeDone: tag.childNumber(.partfileSizeDone) ?? 0,
            sizeXfer: tag.childNumber(.partfileSizeXfer) ?? 0,
            speed: Double(tag.childNumber(.partfileSpeed) ?? 0),
            status: tag.childNumber(.partfileStatus) ?? 6,
            partmetID: tag.childNumber(.partfilePartmetID) ?? 0,
            stopped: tag.childBool(.partfileStopped),
            priority: tag.childNumber(.partfilePrio) ?? 1,
            sources: tag.childNumber(.partfileSourceCount) ?? 0,
            sourcesXfer: tag.childNumber(.partfileSourceCountXfer) ?? 0,
            sourcesA4AF: tag.childNumber(.partfileSourceCountA4AF) ?? 0,
            sourcesNotCurrent: tag.childNumber(.partfileSourceCountNotCurrent) ?? 0,
            category: tag.childNumber(.partfileCat) ?? 0,
            ed2kLink: tag.childString(.partfileED2KLink) ?? "",
            lastSeenComplete: tag.childNumber(.partfileLastSeenComp) ?? 0
        )
    }
}

// MARK: - Uploads

struct UploadItem: Identifiable, Hashable, Codable {
    var id: String
    var userName: String
    var software: String
    var fileName: String
    var upSpeed: Double
    var uploadedSession: UInt64

    static func parse(_ tag: ECTag, index: Int) -> UploadItem {
        let name = tag.childString(.clientName) ?? "?"
        let hashPart = tag.child(.clientHash)?.hashValue16.map(hexString) ?? "\(index)"
        return UploadItem(
            id: hashPart + name,
            userName: name,
            software: tag.childString(.clientSoftVerStr) ?? "",
            fileName: tag.childString(.clientUploadFile) ?? tag.child(.clientUploadFile)?.hashValue16.map(hexString) ?? "",
            upSpeed: Double(tag.childNumber(.clientUpSpeed) ?? 0),
            uploadedSession: tag.childNumber(.clientUploadSession) ?? 0
        )
    }
}

// MARK: - Search

/// Whether a search result matches a file already in the transfer queue or
/// already downloaded, so the UI can say it with a pill (WebStyle.swift).
enum SearchMatch {
    case none
    case downloading   // presente nei trasferimenti: pillola «In coda»
    case completed     // già scaricato in precedenza: pillola «Scaricato»
}

struct SearchResultItem: Identifiable, Hashable {
    var hash: Data
    var name: String
    var size: UInt64
    var sources: UInt64
    var completeSources: UInt64
    var alreadyKnown: Bool

    var id: Data { hash }

    static func parse(_ tag: ECTag) -> SearchResultItem? {
        var hash = tag.child(.partfileHash)?.hashValue16
        if hash == nil { hash = tag.hashValue16 }
        guard let hash else { return nil }
        return SearchResultItem(
            hash: hash,
            name: tag.childString(.partfileName) ?? "?",
            size: tag.childNumber(.partfileSizeFull) ?? 0,
            sources: tag.childNumber(.partfileSourceCount) ?? 0,
            completeSources: tag.childNumber(.partfileSourceCountXfer) ?? 0,
            alreadyKnown: tag.childBool(.knownfileOnQueue)
        )
    }
}

/// One search "tab": results are cached client-side, so old tabs survive
/// even though the daemon only runs the most recent search.
struct SearchSession: Identifiable, Equatable {
    let id = UUID()
    var query: String
    var type: ECSearchType
    var results: [SearchResultItem] = []
    var inProgress = false
    var progress: Double = 0
}

// MARK: - Servers

struct ServerItem: Identifiable, Hashable, Codable {
    var ip: UInt32
    var port: UInt16
    var name: String
    var description: String
    var users: UInt64
    var maxUsers: UInt64
    var files: UInt64
    var ping: UInt64
    var priority: UInt64
    var isStatic: Bool
    var version: String
    var failed: UInt64

    var id: String { "\(ip):\(port)" }
    var address: String { "\(ipString(ip)):\(port)" }

    static func parse(_ tag: ECTag) -> ServerItem? {
        guard let addr = tag.ipv4Value else { return nil }
        return ServerItem(
            ip: addr.ip,
            port: addr.port,
            name: tag.childString(.serverName) ?? ipString(addr.ip),
            description: tag.childString(.serverDesc) ?? "",
            users: tag.childNumber(.serverUsers) ?? 0,
            maxUsers: tag.childNumber(.serverUsersMax) ?? 0,
            files: tag.childNumber(.serverFiles) ?? 0,
            ping: tag.childNumber(.serverPing) ?? 0,
            priority: tag.childNumber(.serverPrio) ?? 1,
            isStatic: tag.childBool(.serverStatic),
            version: tag.childString(.serverVersion) ?? "",
            failed: tag.childNumber(.serverFailed) ?? 0
        )
    }
}

// MARK: - Shared files

struct SharedFileItem: Identifiable, Hashable, Codable {
    var hash: Data
    var name: String
    var size: UInt64
    var priority: UInt64
    var requests: UInt64
    var requestsAll: UInt64
    var accepts: UInt64
    var acceptsAll: UInt64
    var xferred: UInt64
    var xferredAll: UInt64
    var ed2kLink: String

    var id: Data { hash }

    static func parse(_ tag: ECTag) -> SharedFileItem? {
        var hash = tag.hashValue16
        if hash == nil { hash = tag.child(.partfileHash)?.hashValue16 }
        guard let hash else { return nil }
        return SharedFileItem(
            hash: hash,
            // PARTFILE_NAME is the display name; KNOWNFILE_FILENAME is the
            // on-disk path/filename ("/incoming", "002.part") — wrong for UI.
            name: tag.childString(.partfileName) ?? tag.childString(.knownfileFilename) ?? "?",
            size: tag.childNumber(.partfileSizeFull) ?? 0,
            priority: tag.childNumber(.knownfilePrio) ?? 1,
            requests: tag.childNumber(.knownfileReqCount) ?? 0,
            requestsAll: tag.childNumber(.knownfileReqCountAll) ?? 0,
            accepts: tag.childNumber(.knownfileAcceptCount) ?? 0,
            acceptsAll: tag.childNumber(.knownfileAcceptCountAll) ?? 0,
            xferred: tag.childNumber(.knownfileXferred) ?? 0,
            xferredAll: tag.childNumber(.knownfileXferredAll) ?? 0,
            ed2kLink: tag.childString(.partfileED2KLink) ?? ""
        )
    }
}

// MARK: - Stats / connection state

struct StatsSnapshot: Codable, Equatable {
    var ulSpeed: Double = 0
    var dlSpeed: Double = 0
    var ulSpeedLimit: UInt64 = 0
    var dlSpeedLimit: UInt64 = 0
    var ed2kUsers: UInt64 = 0
    var kadUsers: UInt64 = 0
    var ed2kFiles: UInt64 = 0
    var kadFiles: UInt64 = 0
    var totalSources: UInt64 = 0
    var bannedCount: UInt64 = 0
    var uploadQueueLength: UInt64 = 0
    var totalSent: UInt64 = 0
    var totalReceived: UInt64 = 0
    var sharedFileCount: UInt64 = 0
    var kadNodes: UInt64 = 0
    var upOverhead: UInt64 = 0
    var downOverhead: UInt64 = 0

    static func parse(_ p: ECPacket) -> StatsSnapshot {
        var s = StatsSnapshot()
        s.ulSpeed = Double(p.tag(.statsULSpeed)?.numberValue ?? 0)
        s.dlSpeed = Double(p.tag(.statsDLSpeed)?.numberValue ?? 0)
        s.ulSpeedLimit = p.tag(.statsULSpeedLimit)?.numberValue ?? 0
        s.dlSpeedLimit = p.tag(.statsDLSpeedLimit)?.numberValue ?? 0
        s.ed2kUsers = p.tag(.statsED2KUsers)?.numberValue ?? 0
        s.kadUsers = p.tag(.statsKadUsers)?.numberValue ?? 0
        s.ed2kFiles = p.tag(.statsED2KFiles)?.numberValue ?? 0
        s.kadFiles = p.tag(.statsKadFiles)?.numberValue ?? 0
        s.totalSources = p.tag(.statsTotalSrcCount)?.numberValue ?? 0
        s.bannedCount = p.tag(.statsBannedCount)?.numberValue ?? 0
        s.uploadQueueLength = p.tag(.statsULQueueLen)?.numberValue ?? 0
        s.totalSent = p.tag(.statsTotalSentBytes)?.numberValue ?? 0
        s.totalReceived = p.tag(.statsTotalReceivedBytes)?.numberValue ?? 0
        s.sharedFileCount = p.tag(.statsSharedFileCount)?.numberValue ?? 0
        s.kadNodes = p.tag(.statsKadNodes)?.numberValue ?? 0
        s.upOverhead = p.tag(.statsUpOverhead)?.numberValue ?? 0
        s.downOverhead = p.tag(.statsDownOverhead)?.numberValue ?? 0
        return s
    }
}

struct ConnState: Codable, Equatable {
    var ed2kConnected = false
    var ed2kConnecting = false
    var kadOK = false
    var kadFirewalled = false
    var kadRunning = false
    var ed2kID: UInt64 = 0
    var clientID: UInt64 = 0
    var serverName: String = ""
    var serverAddress: String = ""

    var lowID: Bool { ed2kConnected && ed2kID < 16777216 }

    var ed2kLabel: String {
        if ed2kConnected {
            let idKind = lowID ? "LowID" : "HighID"
            return serverName.isEmpty ? String(localized: "Connesso (\(idKind))") : "\(serverName) (\(idKind))"
        }
        if ed2kConnecting { return String(localized: "In connessione…") }
        return String(localized: "Disconnesso")
    }

    var kadLabel: String {
        if !kadRunning { return String(localized: "Fermo") }
        if kadOK { return String(localized: "Connesso (\(kadFirewalled ? "firewalled" : "OK"))") }
        return String(localized: "In connessione…")
    }

    static func parse(_ p: ECPacket) -> ConnState {
        var c = ConnState()
        guard let tag = p.tag(.connState) else { return c }
        let v = tag.numberValue ?? 0
        c.ed2kConnected = v & 0x01 != 0
        c.ed2kConnecting = v & 0x02 != 0
        c.kadOK = v & 0x04 != 0
        c.kadFirewalled = v & 0x08 != 0
        c.kadRunning = v & 0x10 != 0
        c.ed2kID = tag.childNumber(.ed2kID) ?? 0
        c.clientID = tag.childNumber(.clientID) ?? 0
        if let server = tag.child(.server) {
            c.serverName = server.childString(.serverName) ?? ""
            if let addr = server.ipv4Value {
                c.serverAddress = "\(ipString(addr.ip)):\(addr.port)"
            }
        }
        return c
    }
}

// MARK: - Categories

struct CategoryItem: Identifiable, Hashable {
    var index: UInt64
    var title: String
    var path: String
    var comment: String
    var color: UInt64
    var priority: UInt64

    var id: UInt64 { index }
}

// MARK: - Categoria automatica dei download

/// Sceglie la categoria di aMule dal tipo di file, con la stessa regola della pagina web (18/12/2026):
/// audio → Musica, cbr/cbz → Fumetti, pdf/epub → Libri (Fumetti se il nome lo dice), archivi → Fumetti solo se il
/// nome lo dice, programmi → Software, video → XXX / Serie TV / Film. Le categorie si trovano per nome.
enum AutoCategory {
    private static let audio: Set<String> = ["mp3", "flac", "m4a", "aac", "ogg", "oga", "opus", "wav", "wma", "ape", "alac"]
    private static let video: Set<String> = ["mkv", "avi", "mp4", "m4v", "mov", "wmv", "mpg", "mpeg", "m2ts", "ts", "webm",
                                             "divx", "xvid", "ogm", "vob"]
    private static let book: Set<String> = ["pdf", "epub", "mobi", "azw", "azw3", "djvu", "fb2", "lit"]
    private static let comic: Set<String> = ["cbr", "cbz", "cb7", "cbt"]
    private static let archive: Set<String> = ["rar", "zip", "7z"]
    private static let software: Set<String> = ["exe", "msi", "dmg", "pkg", "iso", "img", "apk", "deb", "rpm", "appimage"]
    private static let comicWords = #"\s(fumett[oi]|comics?|manga|graphic novel|bonelli)\s"#
    private static let adultWords = #"\s(xxx|porn|porno|dorcel|brazzers|bangbros|vixen|blacked|tushy|hustler|penthouse|trans|tranny|shemale|tgirls?|milf|hentai|onlyfans|fetish|bdsm|pornstar|legalporno|analvids)\s"#
    private static let episode = #"\s(s\d{1,2}\s?e\d{1,3}|\d{1,2}x\d{2})\s"#
    private static let titles: [String: [String]] = [
        "film": ["film", "movies"], "serie": ["serie tv", "serie", "tv"], "musica": ["musica", "music"],
        "libri": ["libri", "books"], "fumetti": ["fumetti", "comics"], "software": ["software", "programmi"],
        "xxx": ["xxx", "adulti"],
    ]

    /// Tipo di contenuto dal nome del file; `cardCat` è la categoria della scheda di amule-info, se c'è.
    static func kind(name: String, cardCat: String? = nil) -> String? {
        let lower = name.lowercased()
        let ext = (lower as NSString).pathExtension
        let spaced = " " + lower.replacingOccurrences(of: #"[._\-\[\]()]+"#, with: " ", options: .regularExpression) + " "
        func has(_ pattern: String) -> Bool { spaced.range(of: pattern, options: .regularExpression) != nil }
        if audio.contains(ext) { return "musica" }
        if comic.contains(ext) { return "fumetti" }
        if book.contains(ext) { return has(comicWords) ? "fumetti" : "libri" }
        if archive.contains(ext) { return has(comicWords) ? "fumetti" : nil }
        if software.contains(ext) { return "software" }
        if video.contains(ext) {
            if cardCat == "adulti" || has(adultWords) { return "xxx" }
            if cardCat == "serie" || has(episode) { return "serie" }
            return "film"
        }
        return nil
    }

    /// La categoria di aMule per questo file, o nil (= senza categoria).
    static func category(name: String, cardCat: String? = nil, in categories: [CategoryItem]) -> CategoryItem? {
        guard let k = kind(name: name, cardCat: cardCat), let wanted = titles[k] else { return nil }
        return categories.first { $0.index != 0 && wanted.contains($0.title.lowercased()) }
    }
}
