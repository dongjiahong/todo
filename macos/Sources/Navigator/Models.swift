import Foundation
import SwiftUI

enum TaskLimits {
    static let notesMaxLength = 1000

    static func clampedNotes(_ text: String) -> String {
        text.count > notesMaxLength ? String(text.prefix(notesMaxLength)) : text
    }

    static func previewNotes(_ text: String) -> String {
        text.count > notesMaxLength ? String(text.prefix(notesMaxLength)) + "…" : text
    }
}

enum TaskStatus: String, Codable, CaseIterable, Identifiable {
    case todo
    case done

    var id: String { rawValue }

    var label: String {
        switch self {
        case .todo: return "未完成"
        case .done: return "已完成"
        }
    }

    init(from decoder: Decoder) throws {
        let raw = try decoder.singleValueContainer().decode(String.self)
        self = (raw == "done") ? .done : .todo
    }
}

enum TaskPriority: Int, Codable, CaseIterable, Identifiable {
    case none = 0
    case low = 1
    case medium = 2
    case high = 3

    var id: Int { rawValue }

    var label: String {
        switch self {
        case .none: return "无"
        case .low: return "低"
        case .medium: return "中"
        case .high: return "高"
        }
    }

    var bangPrefix: String {
        switch self {
        case .none: return ""
        case .low: return "!"
        case .medium: return "!!"
        case .high: return "!!!"
        }
    }
}

enum ListColor: String, Codable, CaseIterable, Identifiable {
    case blue
    case orange
    case green
    case red
    case purple
    case pink
    case yellow
    case gray

    var id: String { rawValue }

    var color: Color {
        NavTheme.listColor(for: self)
    }

    var label: String {
        switch self {
        case .blue: return "蓝色"
        case .orange: return "橙色"
        case .green: return "绿色"
        case .red: return "红色"
        case .purple: return "紫色"
        case .pink: return "粉色"
        case .yellow: return "黄色"
        case .gray: return "灰色"
        }
    }
}

enum ListIcon: String, Codable, CaseIterable, Identifiable {
    case list
    case work
    case study
    case life
    case home
    case cart
    case star
    case book
    case code
    case heart

    var id: String { rawValue }

    var symbolName: String {
        switch self {
        case .list: return "list.bullet"
        case .work: return "desktopcomputer"
        case .study: return "graduationcap.fill"
        case .life: return "gamecontroller.fill"
        case .home: return "house.fill"
        case .cart: return "cart.fill"
        case .star: return "star.fill"
        case .book: return "book.fill"
        case .code: return "chevron.left.forwardslash.chevron.right"
        case .heart: return "heart.fill"
        }
    }
}

enum RepeatRule: String, Codable, CaseIterable, Identifiable {
    case none = ""
    case daily = "daily"
    case weekdays = "weekdays"
    case weekly = "weekly"
    case monthly = "monthly"
    case yearly = "yearly"

    var id: String { rawValue }

    var label: String {
        switch self {
        case .none: return "不重复"
        case .daily: return "每天"
        case .weekdays: return "工作日"
        case .weekly: return "每周"
        case .monthly: return "每月"
        case .yearly: return "每年"
        }
    }

    init(from decoder: Decoder) throws {
        let raw = try decoder.singleValueContainer().decode(String.self)
        self = RepeatRule(rawValue: raw) ?? .none
    }
}

enum TaskSortOrder: String, CaseIterable, Identifiable {
    case manual
    case dueDate
    case priority
    case createdAt

    var id: String { rawValue }

    var label: String {
        switch self {
        case .manual: return "手动排序"
        case .dueDate: return "按截止日期"
        case .priority: return "按优先级"
        case .createdAt: return "按创建时间"
        }
    }
}

struct SnapshotInfo: Identifiable, Equatable {
    let name: String
    let dateLabel: String
    let sizeText: String
    let url: URL

    var id: String { name }
}

struct QuickParseResult {
    var cleanTitle: String
    var matchedTagIDs: [String]
    var priority: TaskPriority?
    var dueAt: String?
}

enum QuickTitleParser {
    static func parse(_ raw: String, tags: [TagItem]) -> QuickParseResult {
        var title = raw
        var matchedTagIDs: [String] = []
        var priority: TaskPriority? = nil
        var dueAt: String? = nil

        // Match #tag tokens against existing tags
        let tokens = title.split(separator: " ", omittingEmptySubsequences: false).map(String.init)
        var kept: [String] = []
        var i = 0
        while i < tokens.count {
            let tok = tokens[i]
            if tok.hasPrefix("#") && tok.count > 1 {
                let name = String(tok.dropFirst()).lowercased()
                if let tag = tags.first(where: { $0.label.lowercased() == name }) {
                    if !matchedTagIDs.contains(tag.id) { matchedTagIDs.append(tag.id) }
                    i += 1
                    continue
                }
            }
            if tok == "!3" || tok == "!!!" {
                priority = .high
                i += 1
                continue
            } else if tok == "!2" || tok == "!!" {
                priority = .medium
                i += 1
                continue
            } else if tok == "!1" {
                priority = .low
                i += 1
                continue
            }
            if dueAt == nil && (tok == "今天" || tok == "明天" || tok == "后天") {
                let offset = tok == "今天" ? 0 : (tok == "明天" ? 1 : 2)
                var hour = 18
                var minute = 0
                var consumedNext = false
                if i + 1 < tokens.count, let hm = parseTimeToken(tokens[i + 1]) {
                    hour = hm.0
                    minute = hm.1
                    consumedNext = true
                }
                dueAt = DateHelper.presetDate(daysOffset: offset, hour: hour, minute: minute)
                i += consumedNext ? 2 : 1
                continue
            }
            kept.append(tok)
            i += 1
        }
        title = kept.joined(separator: " ").trimmingCharacters(in: .whitespacesAndNewlines)
        if title.isEmpty { title = raw }
        return QuickParseResult(cleanTitle: title, matchedTagIDs: matchedTagIDs, priority: priority, dueAt: dueAt)
    }

    private static func parseTimeToken(_ tok: String) -> (Int, Int)? {
        let normalized = tok.replacingOccurrences(of: "：", with: ":")
        let parts = normalized.split(separator: ":")
        guard parts.count == 2, let h = Int(parts[0]), let m = Int(parts[1]),
              (0...23).contains(h), (0...59).contains(m) else { return nil }
        return (h, m)
    }

    /// Detects an active `#prefix` token at the end of a draft title for live tag autocomplete.
    static func activeTagQuery(in text: String) -> String? {
        guard !text.isEmpty, !text.hasSuffix(" ") else { return nil }
        guard let lastHash = text.lastIndex(of: "#") else { return nil }
        let afterHash = text[text.index(after: lastHash)...]
        if afterHash.contains(" ") { return nil }
        if lastHash > text.startIndex {
            let prev = text[text.index(before: lastHash)]
            if prev != " " && prev != "\t" { return nil }
        }
        return String(afterHash)
    }

    /// Replaces the trailing `#prefix` token with `#selectedLabel `.
    static func replacingActiveTagQuery(in text: String, with label: String) -> String {
        guard let lastHash = text.lastIndex(of: "#") else { return text }
        let prefix = text[..<lastHash]
        return "\(prefix)#\(label) "
    }
}

enum TagHue: String, Codable, CaseIterable, Identifiable {
    case blue
    case green
    case purple
    case amber
    case red

    var id: String { rawValue }

    var color: Color {
        NavTheme.tagColor(for: self)
    }

    var next: TagHue {
        let all = TagHue.allCases
        let idx = all.firstIndex(of: self) ?? 0
        return all[(idx + 1) % all.count]
    }

    init(from decoder: Decoder) throws {
        let raw = try decoder.singleValueContainer().decode(String.self)
        self = TagHue(rawValue: raw) ?? .blue
    }
}

struct SubtaskItem: Codable, Identifiable, Equatable, Hashable {
    var id: String
    var title: String
    var done: Bool
    var order: Int
}

struct TaskListItem: Codable, Identifiable, Equatable, Hashable {
    static let defaultID = "list_reminders"

    var id: String
    var name: String
    var color: String
    var icon: String
    var order: Int
    var updatedAt: Int64
    var deleted: Bool?

    var isDeleted: Bool { deleted == true }
    var listColor: ListColor { ListColor(rawValue: color) ?? .blue }
    var listIcon: ListIcon { ListIcon(rawValue: icon) ?? .list }
    var swiftUIColor: Color { listColor.color }
    var symbolName: String { listIcon.symbolName }
}

struct TaskItem: Codable, Identifiable, Equatable, Hashable {
    var id: String
    var title: String
    var notes: String
    var status: TaskStatus
    var listId: String?
    var parentId: String?
    var flagged: Bool?
    var priority: Int?
    var url: String?
    var subtasks: [SubtaskItem]
    var tagIds: [String]
    var dueAt: String?
    var repeatRule: RepeatRule?
    var attachments: [String]?
    var rank: Double
    var completedAt: Int64?
    var createdAt: Int64
    var updatedAt: Int64
    var deleted: Bool?
    var stamps: [String: Int64]?

    init(
        id: String,
        title: String,
        notes: String,
        status: TaskStatus,
        listId: String? = nil,
        parentId: String? = nil,
        flagged: Bool? = nil,
        priority: Int? = nil,
        url: String? = nil,
        subtasks: [SubtaskItem] = [],
        tagIds: [String] = [],
        dueAt: String? = nil,
        repeatRule: RepeatRule? = nil,
        attachments: [String]? = nil,
        rank: Double = 0,
        completedAt: Int64? = nil,
        createdAt: Int64 = 0,
        updatedAt: Int64 = 0,
        deleted: Bool? = nil,
        stamps: [String: Int64]? = nil
    ) {
        self.id = id
        self.title = title
        self.notes = notes
        self.status = status
        self.listId = listId
        self.parentId = parentId
        self.flagged = flagged
        self.priority = priority
        self.url = url
        self.subtasks = subtasks
        self.tagIds = tagIds
        self.dueAt = dueAt
        self.repeatRule = repeatRule
        self.attachments = attachments
        self.rank = rank
        self.completedAt = completedAt
        self.createdAt = createdAt
        self.updatedAt = updatedAt
        self.deleted = deleted
        self.stamps = stamps
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        title = try c.decodeIfPresent(String.self, forKey: .title) ?? ""
        notes = try c.decodeIfPresent(String.self, forKey: .notes) ?? ""
        status = try c.decodeIfPresent(TaskStatus.self, forKey: .status) ?? .todo
        listId = try c.decodeIfPresent(String.self, forKey: .listId)
        parentId = try c.decodeIfPresent(String.self, forKey: .parentId)
        flagged = try c.decodeIfPresent(Bool.self, forKey: .flagged)
        priority = try c.decodeIfPresent(Int.self, forKey: .priority)
        url = try c.decodeIfPresent(String.self, forKey: .url)
        subtasks = try c.decodeIfPresent([SubtaskItem].self, forKey: .subtasks) ?? []
        tagIds = try c.decodeIfPresent([String].self, forKey: .tagIds) ?? []
        dueAt = try c.decodeIfPresent(String.self, forKey: .dueAt)
        repeatRule = try c.decodeIfPresent(RepeatRule.self, forKey: .repeatRule)
        attachments = try c.decodeIfPresent([String].self, forKey: .attachments)
        rank = try c.decodeIfPresent(Double.self, forKey: .rank) ?? 0
        completedAt = try c.decodeIfPresent(Int64.self, forKey: .completedAt)
        createdAt = try c.decodeIfPresent(Int64.self, forKey: .createdAt) ?? 0
        updatedAt = try c.decodeIfPresent(Int64.self, forKey: .updatedAt) ?? 0
        deleted = try c.decodeIfPresent(Bool.self, forKey: .deleted)
        stamps = try c.decodeIfPresent([String: Int64].self, forKey: .stamps)
    }

    var isDeleted: Bool { deleted == true }
    var isDone: Bool { status == .done }
    var isFlagged: Bool { flagged == true }
    var effectiveListID: String {
        if let listId, !listId.isEmpty { return listId }
        return TaskListItem.defaultID
    }
    var effectiveParentID: String? {
        guard let parentId, !parentId.isEmpty else { return nil }
        return parentId
    }
    var isSubtask: Bool { effectiveParentID != nil }
    var taskPriority: TaskPriority { TaskPriority(rawValue: priority ?? 0) ?? .none }
    var cleanURL: String { (url ?? "").trimmingCharacters(in: .whitespacesAndNewlines) }
    var activeRepeat: RepeatRule { repeatRule ?? .none }
    var attachmentList: [String] { attachments ?? [] }
}

struct TagItem: Codable, Identifiable, Equatable, Hashable {
    var id: String
    var label: String
    var hue: TagHue
    var order: Int
    var updatedAt: Int64
    var deleted: Bool?

    var isDeleted: Bool { deleted == true }
}

struct BoardState: Codable {
    var tasks: [TaskItem]
    var tags: [TagItem]
    var lists: [TaskListItem]?
    var seeded: Bool

    init(tasks: [TaskItem], tags: [TagItem], lists: [TaskListItem]?, seeded: Bool) {
        self.tasks = tasks
        self.tags = tags
        self.lists = lists
        self.seeded = seeded
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        tasks = try c.decodeIfPresent([TaskItem].self, forKey: .tasks) ?? []
        tags = try c.decodeIfPresent([TagItem].self, forKey: .tags) ?? []
        lists = try c.decodeIfPresent([TaskListItem].self, forKey: .lists)
        seeded = try c.decodeIfPresent(Bool.self, forKey: .seeded) ?? false
    }
}

struct DiscoveredPeer: Codable, Identifiable, Equatable {
    var deviceId: String
    var deviceName: String
    var ip: String
    var httpPort: Int
    var lastSeenMs: Int64

    var id: String { deviceId }
}

struct PairedPeer: Codable, Identifiable, Equatable {
    var deviceId: String
    var deviceName: String
    var lastSyncAt: Int64 = 0
    var lastIp: String = ""
    var lastPort: Int = 8787
    var online: Bool = false

    var id: String { deviceId }
}

struct CloudSyncConfig: Codable, Equatable {
    static let defaultProxyURL = "127.0.0.1:7890"

    var enabled: Bool = false
    var endpoint: String = ""
    var bucket: String = ""
    var prefix: String = "todo"
    var region: String = "auto"
    var accessKeyId: String = ""
    var secretAccessKey: String = ""
    var passphrase: String = ""
    var proxyEnabled: Bool = false
    var proxyUrl: String = CloudSyncConfig.defaultProxyURL

    init(
        enabled: Bool = false,
        endpoint: String = "",
        bucket: String = "",
        prefix: String = "todo",
        region: String = "auto",
        accessKeyId: String = "",
        secretAccessKey: String = "",
        passphrase: String = "",
        proxyEnabled: Bool = false,
        proxyUrl: String = CloudSyncConfig.defaultProxyURL
    ) {
        self.enabled = enabled
        self.endpoint = endpoint
        self.bucket = bucket
        self.prefix = prefix
        self.region = region
        self.accessKeyId = accessKeyId
        self.secretAccessKey = secretAccessKey
        self.passphrase = passphrase
        self.proxyEnabled = proxyEnabled
        self.proxyUrl = proxyUrl.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? Self.defaultProxyURL : proxyUrl
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        enabled = try c.decodeIfPresent(Bool.self, forKey: .enabled) ?? false
        endpoint = try c.decodeIfPresent(String.self, forKey: .endpoint) ?? ""
        bucket = try c.decodeIfPresent(String.self, forKey: .bucket) ?? ""
        prefix = try c.decodeIfPresent(String.self, forKey: .prefix) ?? "todo"
        region = try c.decodeIfPresent(String.self, forKey: .region) ?? "auto"
        accessKeyId = try c.decodeIfPresent(String.self, forKey: .accessKeyId) ?? ""
        secretAccessKey = try c.decodeIfPresent(String.self, forKey: .secretAccessKey) ?? ""
        passphrase = try c.decodeIfPresent(String.self, forKey: .passphrase) ?? ""
        proxyEnabled = try c.decodeIfPresent(Bool.self, forKey: .proxyEnabled) ?? false
        let decodedProxy = try c.decodeIfPresent(String.self, forKey: .proxyUrl) ?? ""
        proxyUrl = decodedProxy.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? Self.defaultProxyURL : decodedProxy
    }
}

struct CloudSyncStatus: Codable, Equatable {
    var enabled: Bool = false
    var syncing: Bool = false
    var syncedAt: Int64 = 0
    var lastError: String?
    var lastMode: String?

    init(
        enabled: Bool = false,
        syncing: Bool = false,
        syncedAt: Int64 = 0,
        lastError: String? = nil,
        lastMode: String? = nil
    ) {
        self.enabled = enabled
        self.syncing = syncing
        self.syncedAt = syncedAt
        self.lastError = lastError
        self.lastMode = lastMode
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        enabled = try c.decodeIfPresent(Bool.self, forKey: .enabled) ?? false
        syncing = try c.decodeIfPresent(Bool.self, forKey: .syncing) ?? false
        syncedAt = try c.decodeIfPresent(Int64.self, forKey: .syncedAt) ?? 0
        lastError = try c.decodeIfPresent(String.self, forKey: .lastError)
        lastMode = try c.decodeIfPresent(String.self, forKey: .lastMode)
    }
}

struct SyncStatus: Codable, Equatable {
    var running: Bool = false
    var deviceId: String = ""
    var deviceName: String = "Mac 桌面端"
    var address: String = ""
    var httpPort: Int = 8787
    var activePairingCode: String?
    var pairingExpiresAt: Int64?
    var pairedPeers: [PairedPeer] = []
    var discoveredPeers: [DiscoveredPeer] = []
    var syncedAt: Int64 = 0
    var lastError: String?
    var cloud: CloudSyncStatus?
}

struct SyncEvent: Codable {
    var type: String
    var tasks: [TaskItem]?
    var tags: [TagItem]?
    var lists: [TaskListItem]?
    var status: SyncStatus?
    var at: Int64?
}

enum NavSection: Hashable {
    case today
    case scheduled
    case all
    case flagged
    case completed
    case list(String)
    case allTags
    case tag(String)
}

enum DateHelper {
    private static let dueFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "yyyy-MM-dd'T'HH:mm"
        f.locale = Locale(identifier: "en_US_POSIX")
        return f
    }()

    static func parseDue(_ str: String?) -> Date? {
        guard let str, !str.isEmpty else { return nil }
        return dueFormatter.date(from: str)
    }

    static func formatDue(_ date: Date) -> String {
        dueFormatter.string(from: date)
    }

    static func todayDayNumber() -> Int {
        Calendar.current.component(.day, from: Date())
    }

    static func presetDate(daysOffset: Int, hour: Int, minute: Int = 0) -> String {
        let cal = Calendar.current
        let base = cal.date(byAdding: .day, value: daysOffset, to: Date()) ?? Date()
        var comps = cal.dateComponents([.year, .month, .day], from: base)
        comps.hour = hour
        comps.minute = minute
        let date = cal.date(from: comps) ?? base
        return formatDue(date)
    }

    static func isOverdue(_ dueAt: String?) -> Bool {
        guard let d = parseDue(dueAt) else { return false }
        return d < Date()
    }

    static func isDueToday(_ dueAt: String?) -> Bool {
        guard let d = parseDue(dueAt) else { return false }
        return Calendar.current.isDateInToday(d)
    }

    static func isCompletedToday(_ completedAt: Int64?) -> Bool {
        guard let ms = completedAt, ms > 0 else { return false }
        let date = Date(timeIntervalSince1970: Double(ms) / 1000.0)
        return Calendar.current.isDateInToday(date)
    }

    static func createdLabel(_ ms: Int64) -> String? {
        guard ms > 0 else { return nil }
        let date = Date(timeIntervalSince1970: Double(ms) / 1000.0)
        let cal = Calendar.current
        let time = String(
            format: "%02d:%02d",
            cal.component(.hour, from: date),
            cal.component(.minute, from: date)
        )
        if cal.isDateInToday(date) { return "今天 \(time)" }
        if cal.isDateInYesterday(date) { return "昨天 \(time)" }
        let month = cal.component(.month, from: date)
        let day = cal.component(.day, from: date)
        let year = cal.component(.year, from: date)
        if year == cal.component(.year, from: Date()) {
            return "\(month)月\(day)日 \(time)"
        }
        return "\(year)年\(month)月\(day)日 \(time)"
    }

    static func dueBadge(_ dueAt: String?, settled: Bool = false) -> (text: String, tone: DueTone)? {
        guard let d = parseDue(dueAt) else { return nil }
        let cal = Calendar.current
        let timeStr = String(format: "%02d:%02d", cal.component(.hour, from: d), cal.component(.minute, from: d))
        let now = Date()
        let late = !settled && d < now

        let dayStr: String
        if cal.isDateInToday(d) {
            dayStr = "今天"
        } else if cal.isDateInTomorrow(d) {
            dayStr = "明天"
        } else if cal.isDateInYesterday(d) {
            dayStr = "昨天"
        } else {
            let month = cal.component(.month, from: d)
            let day = cal.component(.day, from: d)
            let year = cal.component(.year, from: d)
            let curYear = cal.component(.year, from: now)
            dayStr = year == curYear ? "\(month)月\(day)日" : "\(year)年\(month)月\(day)日"
        }

        if late {
            return ("\(dayStr) \(timeStr)", .late)
        }
        if !settled && cal.isDateInToday(d) {
            return ("今天 \(timeStr)", .soon)
        }
        return ("\(dayStr) \(timeStr)", .normal)
    }

    private static let completedDayFormatter: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "zh_CN")
        f.dateFormat = "M月d日 EEEE"
        return f
    }()

    private static let linkDetector: NSDataDetector? = try? NSDataDetector(
        types: NSTextCheckingResult.CheckingType.link.rawValue
    )

    static func completedGroupTitle(for ms: Int64?) -> String {
        guard let ms, ms > 0 else { return "更早" }
        let date = Date(timeIntervalSince1970: Double(ms) / 1000.0)
        let cal = Calendar.current
        if cal.isDateInToday(date) { return "今天" }
        if cal.isDateInYesterday(date) { return "昨天" }
        return completedDayFormatter.string(from: date)
    }

    private static var attributedNotesCache: [String: AttributedString] = [:]

    static func attributedNotes(_ text: String) -> AttributedString {
        if let cached = attributedNotesCache[text] {
            return cached
        }
        var attr = AttributedString(text)
        attr.foregroundColor = .secondary
        guard let detector = linkDetector, !text.isEmpty else { return attr }
        let nsRange = NSRange(text.startIndex..<text.endIndex, in: text)
        detector.enumerateMatches(in: text, options: [], range: nsRange) { match, _, _ in
            guard let match, let url = match.url,
                  let swiftRange = Range(match.range, in: text),
                  let attrRange = Range(swiftRange, in: attr) else { return }
            attr[attrRange].link = url
            attr[attrRange].foregroundColor = NavTheme.accentBlue
            attr[attrRange].underlineStyle = .single
        }
        if attributedNotesCache.count > 400 {
            attributedNotesCache.removeAll(keepingCapacity: true)
        }
        attributedNotesCache[text] = attr
        return attr
    }

    static func scheduledGroupTitle(for dueAt: String?) -> String {
        guard let d = parseDue(dueAt) else { return "未定日期" }
        let cal = Calendar.current
        let now = Date()
        let startOfToday = cal.startOfDay(for: now)
        let startOfDue = cal.startOfDay(for: d)
        let month = cal.component(.month, from: d)
        let day = cal.component(.day, from: d)
        let wds = ["周日", "周一", "周二", "周三", "周四", "周五", "周六"]
        let wd = wds[cal.component(.weekday, from: d) - 1]
        if startOfDue < startOfToday {
            return "已逾期"
        }
        if cal.isDateInToday(d) {
            return "今天 · \(month)月\(day)日"
        }
        if cal.isDateInTomorrow(d) {
            return "明天 · \(month)月\(day)日"
        }
        if let weekLater = cal.date(byAdding: .day, value: 7, to: startOfToday), startOfDue < weekLater {
            return "\(wd) · \(month)月\(day)日"
        }
        let year = cal.component(.year, from: d)
        let curYear = cal.component(.year, from: now)
        return year == curYear ? "\(month)月\(day)日 · \(wd)" : "\(year)年\(month)月\(day)日"
    }
}

enum DueTone {
    case normal
    case soon
    case late
}
