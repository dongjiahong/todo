import AppKit
import Foundation
import Observation
import SwiftUI
import UserNotifications

struct UndoAction: Equatable {
    let id = UUID()
    let message: String
    let perform: () -> Void
    let redo: (() -> Void)?

    init(message: String, perform: @escaping () -> Void, redo: (() -> Void)? = nil) {
        self.message = message
        self.perform = perform
        self.redo = redo
    }

    static func == (lhs: UndoAction, rhs: UndoAction) -> Bool {
        lhs.id == rhs.id
    }
}

enum AppAppearance: String, CaseIterable, Identifiable {
    case system
    case light
    case dark

    var id: String { rawValue }
    var label: String {
        switch self {
        case .system: return "跟随系统"
        case .light: return "浅色"
        case .dark: return "深色"
        }
    }
    var colorScheme: ColorScheme? {
        switch self {
        case .system: return nil
        case .light: return .light
        case .dark: return .dark
        }
    }
}

enum SettingsTab: Hashable {
    case general
    case sync
    case cloud
    case data
}

enum NotificationPermissionState: String {
    case unknown
    case authorized
    case denied
    case unsupported

    var label: String {
        switch self {
        case .authorized: return "已开启"
        case .denied: return "已被系统拒绝"
        case .unknown: return "尚未授权"
        case .unsupported: return "当前运行环境不支持"
        }
    }
}

enum TaskFocusField: Equatable {
    case title
    case notes
}

struct TaskFocusRequest: Equatable {
    let id = UUID()
    let taskID: String
    let field: TaskFocusField
}

struct TaskDisplayRow: Identifiable, Equatable {
    let task: TaskItem
    let isSubtask: Bool
    let childCount: Int

    var id: String { task.id }
}

/// Precomputed O(1) lookup index rebuilt once per state mutation instead of scanning per SwiftUI row.
private struct BoardIndex {
    var liveTasks: [TaskItem] = []
    var liveTags: [TagItem] = []
    var liveLists: [TaskListItem] = []
    var taskByID: [String: TaskItem] = [:]
    var tagByID: [String: TagItem] = [:]
    var listByID: [String: TaskListItem] = [:]

    var todayTasks: [TaskItem] = []
    var scheduledTasks: [TaskItem] = []
    var allActiveTasks: [TaskItem] = []
    var flaggedTasks: [TaskItem] = []
    var completedTasks: [TaskItem] = []

    var activeByList: [String: [TaskItem]] = [:]
    var completedByList: [String: [TaskItem]] = [:]
    var activeSubtasksByParent: [String: [TaskItem]] = [:]
    var subtaskProgressByParent: [String: (done: Int, total: Int)] = [:]

    static func build(tasks: [TaskItem], tags: [TagItem], lists: [TaskListItem]) -> BoardIndex {
        var idx = BoardIndex()
        let activeTags = tags.filter { !$0.isDeleted }.sorted { $0.order < $1.order }
        idx.liveTags = activeTags
        idx.tagByID = Dictionary(uniqueKeysWithValues: activeTags.map { ($0.id, $0) })

        let activeLists = lists.filter { !$0.isDeleted }.sorted { $0.order < $1.order }
        if activeLists.isEmpty {
            idx.liveLists = [TaskListItem(
                id: TaskListItem.defaultID,
                name: "提醒",
                color: ListColor.orange.rawValue,
                icon: ListIcon.list.rawValue,
                order: 0,
                updatedAt: 0,
                deleted: false
            )]
        } else {
            idx.liveLists = activeLists
        }
        idx.listByID = Dictionary(uniqueKeysWithValues: idx.liveLists.map { ($0.id, $0) })

        let live = tasks.filter { !$0.isDeleted }
        idx.liveTasks = live
        idx.taskByID.reserveCapacity(live.count)

        var active: [TaskItem] = []
        var completed: [TaskItem] = []
        var today: [TaskItem] = []
        var scheduled: [TaskItem] = []
        var flagged: [TaskItem] = []
        var activeByList: [String: [TaskItem]] = [:]
        var completedByList: [String: [TaskItem]] = [:]
        var activeSubs: [String: [TaskItem]] = [:]
        var progress: [String: (done: Int, total: Int)] = [:]

        // Precompute current local timestamp string once for O(1) ASCII dueAt comparison
        // instead of invoking DateFormatter + Calendar twice per task.
        let nowStr = DateHelper.formatDue(Date())
        let todayPrefix = String(nowStr.prefix(10))

        for t in live {
            idx.taskByID[t.id] = t
            if let pid = t.effectiveParentID {
                var cur = progress[pid] ?? (0, 0)
                cur.total += 1
                if t.isDone { cur.done += 1 }
                progress[pid] = cur
            }
            if t.isDone {
                completed.append(t)
                completedByList[t.effectiveListID, default: []].append(t)
            } else {
                active.append(t)
                activeByList[t.effectiveListID, default: []].append(t)
                if let pid = t.effectiveParentID {
                    activeSubs[pid, default: []].append(t)
                }
                if let due = t.dueAt, !due.isEmpty {
                    scheduled.append(t)
                    if due < nowStr || due.hasPrefix(todayPrefix) {
                        today.append(t)
                    }
                }
                if t.isFlagged {
                    flagged.append(t)
                }
            }
        }

        scheduled.sort { ($0.dueAt ?? "") < ($1.dueAt ?? "") }
        completed.sort { ($0.completedAt ?? 0) > ($1.completedAt ?? 0) }
        for (lid, list) in completedByList {
            completedByList[lid] = list.sorted { ($0.completedAt ?? 0) > ($1.completedAt ?? 0) }
        }

        idx.allActiveTasks = active
        idx.completedTasks = completed
        idx.todayTasks = today
        idx.scheduledTasks = scheduled
        idx.flaggedTasks = flagged
        idx.activeByList = activeByList
        idx.completedByList = completedByList
        idx.activeSubtasksByParent = activeSubs
        idx.subtaskProgressByParent = progress
        return idx
    }
}

@Observable
@MainActor
final class NavigatorStore {
    // Raw backing arrays are @ObservationIgnored; `index` is the single observed
    // derived snapshot so every mutation fires exactly one atomic SwiftUI update.
    @ObservationIgnored var tasks: [TaskItem] = []
    @ObservationIgnored var tags: [TagItem] = []
    @ObservationIgnored var lists: [TaskListItem] = []
    private var index = BoardIndex()

    var syncStatus: SyncStatus = SyncStatus()
    var isSyncing: Bool = false
    var dataDirPath: String = ""
    var notificationState: NotificationPermissionState = .unknown
    @ObservationIgnored private var lastDockBadge: String? = nil

    var leadReminderMinutes: Int = UserDefaults.standard.integer(forKey: "todo.leadReminderMinutes") {
        didSet {
            UserDefaults.standard.set(leadReminderMinutes, forKey: "todo.leadReminderMinutes")
            refreshSystemChrome()
        }
    }

    var section: NavSection = .all
    var selectedTaskID: String?
    var selectedTaskIDs: Set<String> = []
    var editingTaskID: String?
    var focusRequest: TaskFocusRequest?
    var inspectorTaskID: String?
    var inspectorAnchorScreenPoint: CGPoint?
    var collapsedParentIDs: Set<String> = []
    var completingTaskIDs: Set<String> = []
    var showCompletedInSection: Bool = false
    var searchQuery: String = ""
    var focusSearchTrigger: Int = 0

    var sortOrder: TaskSortOrder = TaskSortOrder(rawValue: UserDefaults.standard.string(forKey: "nav.sortOrder") ?? "") ?? .manual {
        didSet { UserDefaults.standard.set(sortOrder.rawValue, forKey: "nav.sortOrder") }
    }
    var priorityFilter: TaskPriority? = nil

    var appearance: AppAppearance = AppAppearance(rawValue: UserDefaults.standard.string(forKey: "nav.appearance") ?? "") ?? .system {
        didSet { UserDefaults.standard.set(appearance.rawValue, forKey: "nav.appearance") }
    }

    var showAddListSheet: Bool = false
    var editingList: TaskListItem?
    var showTagManager: Bool = false
    var showSettings: Bool = false
    var settingsTab: SettingsTab = .general
    var showCommandPalette: Bool = false

    // Multi-image Lightbox state (with backward-compatible single-path computed accessor)
    var previewImagePaths: [String] = []
    var previewImageIndex: Int = 0
    var previewImagePath: String? {
        get {
            guard previewImagePaths.indices.contains(previewImageIndex) else { return nil }
            return previewImagePaths[previewImageIndex]
        }
        set {
            if let path = newValue {
                previewImagePaths = [path]
                previewImageIndex = 0
            } else {
                previewImagePaths = []
                previewImageIndex = 0
            }
        }
    }

    func openImagePreview(paths: [String], initialIndex: Int = 0) {
        guard !paths.isEmpty else { return }
        previewImagePaths = paths
        previewImageIndex = min(max(initialIndex, 0), paths.count - 1)
    }

    func closeImagePreview() {
        previewImagePaths = []
        previewImageIndex = 0
    }

    // Multi-step Undo/Redo stack + toast banner
    var undoBanner: UndoAction?
    var undoStack: [UndoAction] = []
    var redoStack: [UndoAction] = []
    private let maxUndoDepth = 30
    private var undoTimer: Timer?

    private var pendingSaves: [String: Task<Void, Never>] = [:]
    private var pendingDrafts: [String: TaskItem] = [:]
    private var notificationDebounceTask: Task<Void, Never>?
    private var lastForegroundSyncAt: Date = .distantPast
    private var activeObserver: NSObjectProtocol?
    private var sleepObserver: NSObjectProtocol?

    private let bridge = CoreBridge.shared
    private let notifications = NotificationManager.shared
    private let coreWriteQueue = DispatchQueue(label: "com.lele.todo.core-write", qos: .userInitiated)

    var canUndo: Bool { !undoStack.isEmpty || undoBanner != nil }
    var canRedo: Bool { !redoStack.isEmpty }

    private func rebuildIndex() {
        index = BoardIndex.build(tasks: tasks, tags: tags, lists: lists)
    }

    private func sortTasksLikeCore(_ items: [TaskItem]) -> [TaskItem] {
        items.sorted { a, b in
            if a.isDone != b.isDone { return !a.isDone }
            if a.isDone { return (a.completedAt ?? 0) > (b.completedAt ?? 0) }
            if a.rank != b.rank { return a.rank < b.rank }
            return a.createdAt < b.createdAt
        }
    }

    private func upsertLocalTasks(_ incoming: [TaskItem], sort: Bool = false) {
        guard !incoming.isEmpty else { return }
        var map = Dictionary(uniqueKeysWithValues: tasks.map { ($0.id, $0) })
        for item in incoming {
            map[item.id] = item
        }
        var next = Array(map.values)
        if sort {
            next = sortTasksLikeCore(next)
        } else {
            next = sortTasksLikeCore(next)
        }
        tasks = next
        rebuildIndex()
    }

    private func upsertLocalLists(_ incoming: [TaskListItem]) {
        guard !incoming.isEmpty else { return }
        var map = Dictionary(uniqueKeysWithValues: lists.map { ($0.id, $0) })
        for item in incoming {
            map[item.id] = item
        }
        lists = Array(map.values).sorted {
            if $0.order != $1.order { return $0.order < $1.order }
            return $0.id < $1.id
        }
        rebuildIndex()
    }

    private func upsertLocalTags(_ incoming: [TagItem]) {
        guard !incoming.isEmpty else { return }
        var map = Dictionary(uniqueKeysWithValues: tags.map { ($0.id, $0) })
        for item in incoming {
            map[item.id] = item
        }
        tags = Array(map.values).sorted {
            if $0.order != $1.order { return $0.order < $1.order }
            return $0.id < $1.id
        }
        rebuildIndex()
    }

    var liveTasks: [TaskItem] { index.liveTasks }
    var liveTags: [TagItem] { index.liveTags }
    var liveLists: [TaskListItem] { index.liveLists }

    func list(for id: String?) -> TaskListItem {
        let target = (id?.isEmpty == false) ? id! : TaskListItem.defaultID
        return index.listByID[target] ?? index.liveLists[0]
    }

    func tag(for id: String) -> TagItem? {
        index.tagByID[id]
    }

    func task(for id: String) -> TaskItem? {
        index.taskByID[id]
    }

    func bootstrap() {
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
        let dir = appSupport.appendingPathComponent("com.lele.navigator", isDirectory: true).path
        self.dataDirPath = dir
        bridge.open(dataDir: dir) { [weak self] event in
            Task { @MainActor [weak self] in
                self?.handleSyncEvent(event)
            }
        }
        reload()
        syncStatus = bridge.startSync(serve: true, port: 8787)
        notifications.setup(
            onComplete: { [weak self] id in self?.toggleComplete(id: id) },
            onSnooze: { [weak self] id in self?.snoozeTask(id: id, hours: 1) },
            onOpen: { [weak self] id in
                self?.selectedTaskID = id
                self?.editingTaskID = nil
                self?.inspectorAnchorScreenPoint = nil
                self?.inspectorTaskID = id
                NSApp.activate(ignoringOtherApps: true)
            }
        )
        GlobalHotkeyManager.shared.registerOptionSpace { [weak self] in
            guard let self else { return }
            QuickCapturePanelController.shared.toggle(store: self)
        }
        if activeObserver == nil {
            activeObserver = NotificationCenter.default.addObserver(
                forName: NSApplication.didBecomeActiveNotification,
                object: nil,
                queue: .main
            ) { [weak self] _ in
                Task { @MainActor [weak self] in
                    guard let self else { return }
                    let now = Date()
                    if now.timeIntervalSince(self.lastForegroundSyncAt) > 5.0 {
                        self.lastForegroundSyncAt = now
                        self.syncNow()
                    }
                }
            }
        }
        if sleepObserver == nil {
            sleepObserver = NSWorkspace.shared.notificationCenter.addObserver(
                forName: NSWorkspace.willSleepNotification,
                object: nil,
                queue: nil
            ) { _ in
                CoreBridge.shared.flushBeforeSleep()
            }
        }
        refreshSystemChrome()
    }

    func openSettings(tab: SettingsTab = .general) {
        settingsTab = tab
        showSettings = true
    }

    var isSearching: Bool {
        !searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    var globalSearchResults: [TaskItem] {
        guard isSearching else { return [] }
        return liveTasks.filter { matchesSearch($0) }
    }

    func reload() {
        let state = bridge.loadBoard()
        self.tasks = state.tasks
        self.tags = state.tags
        self.lists = state.lists ?? []
        rebuildIndex()
        refreshSystemChrome()
    }

    private func handleSyncEvent(_ event: SyncEvent) {
        if event.type == "status", let status = event.status {
            self.syncStatus = status
        } else if event.type == "rows" {
            let hasDelta = !(event.tasks ?? []).isEmpty || !(event.tags ?? []).isEmpty || !(event.lists ?? []).isEmpty
            if hasDelta {
                if let ts = event.tasks, !ts.isEmpty { upsertLocalTasks(ts) }
                if let tgs = event.tags, !tgs.isEmpty { upsertLocalTags(tgs) }
                if let ls = event.lists, !ls.isEmpty { upsertLocalLists(ls) }
                refreshSystemChrome(rescheduleNotifications: !(event.tasks ?? []).isEmpty)
            } else {
                reload()
            }
        }
    }

    // MARK: - Smart Lists & Counts (O(1) Indexed)

    func matchesSearch(_ task: TaskItem) -> Bool {
        let q = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if q.isEmpty { return true }
        if task.title.lowercased().contains(q)
            || task.notes.lowercased().contains(q)
            || task.cleanURL.lowercased().contains(q) {
            return true
        }
        if task.subtasks.contains(where: { $0.title.lowercased().contains(q) }) {
            return true
        }
        for tid in task.tagIds {
            if let tag = index.tagByID[tid],
               tag.label.lowercased().contains(q) {
                return true
            }
        }
        return false
    }

    var todayTasks: [TaskItem] { index.todayTasks }
    var scheduledTasks: [TaskItem] { index.scheduledTasks }
    var allActiveTasks: [TaskItem] { index.allActiveTasks }
    var flaggedTasks: [TaskItem] { index.flaggedTasks }
    var completedTasks: [TaskItem] { index.completedTasks }

    func activeTasks(in listID: String) -> [TaskItem] {
        index.activeByList[listID] ?? []
    }

    func completedTasks(in listID: String) -> [TaskItem] {
        index.completedByList[listID] ?? []
    }

    func activeTasks(forTag tagID: String) -> [TaskItem] {
        allActiveTasks.filter { $0.tagIds.contains(tagID) }
    }

    func allTaggedActiveTasks() -> [TaskItem] {
        allActiveTasks.filter { !$0.tagIds.isEmpty }
    }

    var todayCount: Int { index.todayTasks.count }
    var scheduledCount: Int { index.scheduledTasks.count }
    var allActiveCount: Int { index.allActiveTasks.count }
    var flaggedCount: Int { index.flaggedTasks.count }

    var completedCountForCurrentSection: Int {
        switch section {
        case .all, .completed:
            return completedTasks.count
        case .today:
            return completedTasks.filter { DateHelper.isCompletedToday($0.completedAt) }.count
        case .scheduled:
            return completedTasks.filter { $0.dueAt?.isEmpty == false }.count
        case .flagged:
            return completedTasks.filter { $0.isFlagged }.count
        case .list(let id):
            return completedTasks(in: id).count
        case .allTags:
            return completedTasks.filter { !$0.tagIds.isEmpty }.count
        case .tag(let id):
            return completedTasks.filter { $0.tagIds.contains(id) }.count
        }
    }

    var completedTasksForCurrentSection: [TaskItem] {
        switch section {
        case .all, .completed:
            return completedTasks
        case .today:
            return completedTasks.filter { DateHelper.isCompletedToday($0.completedAt) }
        case .scheduled:
            return completedTasks.filter { $0.dueAt?.isEmpty == false }
        case .flagged:
            return completedTasks.filter { $0.isFlagged }
        case .list(let id):
            return completedTasks(in: id)
        case .allTags:
            return completedTasks.filter { !$0.tagIds.isEmpty }
        case .tag(let id):
            return completedTasks.filter { $0.tagIds.contains(id) }
        }
    }

    // MARK: - Selection, Focus & Subtask Hierarchy

    func selectTask(_ id: String?) {
        if let prev = editingTaskID {
            flushPendingSave(id: prev)
            commitInlineEditIfEmpty(id: prev)
            editingTaskID = nil
            focusRequest = nil
        }
        selectedTaskID = id
        NSApp.keyWindow?.makeFirstResponder(nil)
    }

    func openInspector(id: String) {
        selectedTaskID = id
        inspectorAnchorScreenPoint = NSEvent.mouseLocation
        inspectorTaskID = id
    }

    func closeInspector() {
        inspectorTaskID = nil
    }

    func beginEditing(_ id: String, field: TaskFocusField) {
        if let prev = editingTaskID, prev != id {
            flushPendingSave(id: prev)
            commitInlineEditIfEmpty(id: prev)
        }
        selectedTaskID = id
        editingTaskID = id
        focusRequest = TaskFocusRequest(taskID: id, field: field)
    }

    func endEditing(keepSelection: Bool = true) {
        if let prev = editingTaskID {
            flushPendingSave(id: prev)
            commitInlineEditIfEmpty(id: prev)
        }
        editingTaskID = nil
        focusRequest = nil
        if !keepSelection {
            selectedTaskID = nil
        }
        NSApp.keyWindow?.makeFirstResponder(nil)
    }

    func flushPendingSave(id: String) {
        pendingSaves.removeValue(forKey: id)?.cancel()
        guard let draft = pendingDrafts.removeValue(forKey: id) else { return }
        publishDraft(draft)
        saveTaskAsync(draft)
    }

    private func editableTask(id: String) -> TaskItem? {
        if let draft = pendingDrafts[id] { return draft }
        return index.taskByID[id]
    }

    private func publishDraft(_ draft: TaskItem) {
        if let idx = tasks.firstIndex(where: { $0.id == draft.id }) {
            tasks[idx] = draft
        } else {
            tasks.append(draft)
        }
        rebuildIndex()
    }

    private func saveTaskAsync(_ task: TaskItem) {
        coreWriteQueue.async {
            _ = CoreBridge.shared.saveTask(task)
        }
    }

    func toggleCollapse(parentID: String) {
        MacHaptics.levelChange()
        if collapsedParentIDs.contains(parentID) {
            collapsedParentIDs.remove(parentID)
        } else {
            collapsedParentIDs.insert(parentID)
        }
    }

    func isCollapsed(parentID: String) -> Bool {
        collapsedParentIDs.contains(parentID)
    }

    func activeSubtasks(of parentID: String) -> [TaskItem] {
        index.activeSubtasksByParent[parentID] ?? []
    }

    func subtaskProgress(of parentID: String) -> (done: Int, total: Int) {
        index.subtaskProgressByParent[parentID] ?? (0, 0)
    }

    func toggleMultiSelect(_ id: String) {
        endEditing(keepSelection: true)
        if selectedTaskIDs.contains(id) {
            selectedTaskIDs.remove(id)
        } else {
            if let cur = selectedTaskID, !selectedTaskIDs.contains(cur) {
                selectedTaskIDs.insert(cur)
            }
            selectedTaskIDs.insert(id)
        }
        selectedTaskID = id
    }

    func clearMultiSelect() {
        selectedTaskIDs.removeAll()
    }

    func batchMoveToList(_ listID: String) {
        let ids = Array(selectedTaskIDs)
        guard !ids.isEmpty else { return }
        for id in ids { moveTaskToList(id: id, listID: listID) }
        selectedTaskIDs.removeAll()
        MacHaptics.tap()
    }

    func batchSetDue(_ dueAt: String?) {
        let ids = Array(selectedTaskIDs)
        guard !ids.isEmpty else { return }
        for id in ids {
            patchTask(id: id) { t, now in
                t.dueAt = dueAt
                t.stamps?["dueAt"] = now
            }
        }
        selectedTaskIDs.removeAll()
        MacHaptics.tap()
    }

    func batchDelete() {
        let ids = Array(selectedTaskIDs)
        guard !ids.isEmpty else { return }
        selectedTaskIDs.removeAll()
        var allDeleted: [String] = []
        for id in ids {
            guard index.taskByID[id] != nil else { continue }
            let childIDs = liveTasks.filter { $0.effectiveParentID == id }.map(\.id)
            allDeleted.append(id)
            allDeleted.append(contentsOf: childIDs)
        }
        let uniqueDeleted = Array(Set(allDeleted))
        guard !uniqueDeleted.isEmpty else { return }
        setDeletedBatch(uniqueDeleted, deleted: true)
        MacHaptics.tap()
        pushUndo(
            message: "已删除 \(ids.count) 项提醒事项",
            undo: { [weak self] in self?.setDeletedBatch(uniqueDeleted, deleted: false) },
            redo: { [weak self] in self?.setDeletedBatch(uniqueDeleted, deleted: true) }
        )
    }

    private func setDeletedBatch(_ ids: [String], deleted: Bool) {
        let now = Int64(Date().timeIntervalSince1970 * 1000)
        var changed: [TaskItem] = []
        for targetID in ids {
            pendingSaves.removeValue(forKey: targetID)?.cancel()
            pendingDrafts.removeValue(forKey: targetID)
            if deleted {
                if selectedTaskID == targetID { selectedTaskID = nil }
                if editingTaskID == targetID { editingTaskID = nil }
                if inspectorTaskID == targetID { inspectorTaskID = nil }
            }
            if var t = tasks.first(where: { $0.id == targetID }) {
                t.deleted = deleted
                t.updatedAt = now
                if t.stamps == nil { t.stamps = [:] }
                t.stamps?["deleted"] = now
                changed.append(t)
            }
        }
        upsertLocalTasks(changed)
        refreshSystemChrome(rescheduleNotifications: true)
        coreWriteQueue.async {
            for targetID in ids {
                CoreBridge.shared.deleteTask(id: targetID, deleted: deleted)
            }
        }
    }

    func reorderTask(draggedID: String, beforeTargetID targetID: String) {
        guard draggedID != targetID,
              let dragged = index.taskByID[draggedID],
              let target = index.taskByID[targetID],
              !dragged.isDone, !target.isDone else { return }
        let targetListID = target.effectiveListID
        let targetParentID = target.effectiveParentID
        let siblings = activeTasks(in: targetListID)
            .filter { $0.effectiveParentID == targetParentID && $0.id != draggedID }
            .sorted { a, b in a.rank != b.rank ? a.rank < b.rank : a.createdAt < b.createdAt }
        let newRank: Double
        if let idx = siblings.firstIndex(where: { $0.id == targetID }) {
            let nextRank = siblings[idx].rank
            if idx == 0 {
                newRank = nextRank - 500
            } else {
                let prevRank = siblings[idx - 1].rank
                newRank = (prevRank + nextRank) / 2.0
            }
        } else {
            newRank = target.rank - 100
        }
        MacHaptics.align()
        patchTask(id: draggedID, rescheduleNotifications: false, resort: true) { t, now in
            t.listId = targetListID
            t.parentId = targetParentID
            t.rank = newRank
            t.stamps?["listId"] = now
            t.stamps?["parentId"] = now
            t.stamps?["rank"] = now
        }
    }

    func toggleCompleteAnimated(id: String) {
        guard let task = index.taskByID[id] else { return }
        if task.isDone {
            toggleComplete(id: id, forceDone: false)
            return
        }
        if completingTaskIDs.contains(id) { return }
        MacHaptics.tap()
        completingTaskIDs.insert(id)
        if editingTaskID == id {
            endEditing(keepSelection: false)
        }
        Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 340_000_000)
            guard let self else { return }
            self.completingTaskIDs.remove(id)
            self.toggleComplete(id: id, forceDone: true)
        }
    }

    func applyQuickSyntaxIfNeeded(id: String) {
        guard let task = editableTask(id: id) else { return }
        let parsed = QuickTitleParser.parse(task.title, tags: liveTags)
        let hasChanges = parsed.cleanTitle != task.title
            || !parsed.matchedTagIDs.isEmpty
            || parsed.priority != nil
            || (parsed.dueAt != nil && (task.dueAt == nil || task.dueAt!.isEmpty))
        guard hasChanges else { return }
        patchTask(id: id) { t, now in
            t.title = parsed.cleanTitle
            t.stamps?["title"] = now
            for tid in parsed.matchedTagIDs where !t.tagIds.contains(tid) {
                t.tagIds.append(tid)
                t.stamps?["tagIds"] = now
            }
            if let p = parsed.priority {
                t.priority = p.rawValue
                t.stamps?["priority"] = now
            }
            if let due = parsed.dueAt, (t.dueAt == nil || t.dueAt!.isEmpty) {
                t.dueAt = due
                t.stamps?["dueAt"] = now
            }
        }
    }

    func listSnapshots() -> [SnapshotInfo] {
        guard !dataDirPath.isEmpty else { return [] }
        let dir = URL(fileURLWithPath: dataDirPath).appendingPathComponent("backups", isDirectory: true)
        guard let entries = try? FileManager.default.contentsOfDirectory(
            at: dir,
            includingPropertiesForKeys: [.fileSizeKey],
            options: [.skipsHiddenFiles]
        ) else { return [] }
        return entries
            .filter { $0.lastPathComponent.hasPrefix("navigator-") && $0.pathExtension == "json" }
            .sorted { $0.lastPathComponent > $1.lastPathComponent }
            .map { url in
                let name = url.lastPathComponent
                let dateLabel = name
                    .replacingOccurrences(of: "navigator-", with: "")
                    .replacingOccurrences(of: ".json", with: "")
                let size = (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
                let sizeText = size >= 1024 ? String(format: "%.1f KB", Double(size) / 1024.0) : "\(size) B"
                return SnapshotInfo(name: name, dateLabel: dateLabel, sizeText: sizeText, url: url)
            }
    }

    func restoreSnapshot(_ snap: SnapshotInfo) {
        guard let raw = try? String(contentsOf: snap.url, encoding: .utf8), !raw.isEmpty else { return }
        bridge.importJSON(raw)
        reload()
        showToast(message: "已从快照 \(snap.dateLabel) 合并恢复数据")
    }

    private func sortTopLevel(_ items: [TaskItem]) -> [TaskItem] {
        let filtered: [TaskItem]
        if let pf = priorityFilter {
            filtered = items.filter { $0.taskPriority == pf }
        } else {
            filtered = items
        }
        switch sortOrder {
        case .manual:
            return filtered
        case .dueDate:
            return filtered.sorted { a, b in
                let da = a.dueAt ?? "9999-99-99"
                let db = b.dueAt ?? "9999-99-99"
                if da != db { return da < db }
                return a.rank < b.rank
            }
        case .priority:
            return filtered.sorted { a, b in
                if a.taskPriority.rawValue != b.taskPriority.rawValue {
                    return a.taskPriority.rawValue > b.taskPriority.rawValue
                }
                return a.rank < b.rank
            }
        case .createdAt:
            return filtered.sorted { $0.createdAt > $1.createdAt }
        }
    }

    func orderedHierarchy(from source: [TaskItem], includeCompletedChildren: Bool = false) -> [TaskDisplayRow] {
        let idSet = Set(source.map(\.id))
        let byID = Dictionary(uniqueKeysWithValues: source.map { ($0.id, $0) })
        var childrenByParent: [String: [TaskItem]] = [:]
        var childIDSet = Set<String>()

        for task in source {
            if let pid = task.effectiveParentID,
               pid != task.id,
               idSet.contains(pid),
               byID[pid]?.effectiveParentID == nil {
                childrenByParent[pid, default: []].append(task)
                childIDSet.insert(task.id)
            }
        }

        var completedChildrenByParent: [String: [TaskItem]] = [:]
        if includeCompletedChildren {
            for task in completedTasks {
                if let pid = task.effectiveParentID,
                   !idSet.contains(task.id),
                   let parent = byID[pid],
                   !parent.isDone,
                   parent.effectiveParentID == nil {
                    completedChildrenByParent[pid, default: []].append(task)
                }
            }
            for (pid, kids) in completedChildrenByParent {
                completedChildrenByParent[pid] = kids.sorted { a, b in
                    if a.rank != b.rank { return a.rank < b.rank }
                    return a.createdAt < b.createdAt
                }
            }
        }

        let topLevel = sortTopLevel(source.filter { !childIDSet.contains($0.id) })
        var rows: [TaskDisplayRow] = []
        rows.reserveCapacity(source.count)
        for task in topLevel {
            let activeKids = childrenByParent[task.id] ?? []
            let doneKids = completedChildrenByParent[task.id] ?? []
            let totalKids = activeKids.count + doneKids.count
            rows.append(TaskDisplayRow(task: task, isSubtask: false, childCount: totalKids))
            if totalKids > 0 && !collapsedParentIDs.contains(task.id) {
                for child in activeKids {
                    rows.append(TaskDisplayRow(task: child, isSubtask: true, childCount: 0))
                }
                for child in doneKids {
                    rows.append(TaskDisplayRow(task: child, isSubtask: true, childCount: 0))
                }
            }
        }
        return rows
    }

    var visibleActiveParentIDsInCurrentSection: Set<String> {
        let activeSource: [TaskItem]
        switch section {
        case .all:
            activeSource = allActiveTasks
        case .today:
            activeSource = todayTasks
        case .scheduled:
            activeSource = scheduledTasks
        case .flagged:
            activeSource = flaggedTasks
        case .completed:
            return []
        case .list(let listID):
            activeSource = activeTasks(in: listID)
        case .allTags:
            activeSource = allTaggedActiveTasks()
        case .tag(let tagID):
            activeSource = activeTasks(forTag: tagID)
        }
        return Set(activeSource.filter { !$0.isDone && $0.effectiveParentID == nil }.map(\.id))
    }

    var completedTasksNotUnderActiveParentsForCurrentSection: [TaskItem] {
        let activeParents = visibleActiveParentIDsInCurrentSection
        return completedTasksForCurrentSection.filter { task in
            guard let pid = task.effectiveParentID else { return true }
            return !activeParents.contains(pid)
        }
    }

    var activeActionTaskID: String? {
        selectedTaskID ?? editingTaskID
    }

    func canIndentTask(id: String) -> Bool {
        guard let task = index.taskByID[id],
              !task.isDone,
              task.effectiveParentID == nil,
              activeSubtasks(of: id).isEmpty else {
            return false
        }
        let topLevel = activeTasks(in: task.effectiveListID).filter { $0.effectiveParentID == nil }
        guard let idx = topLevel.firstIndex(where: { $0.id == id }) else { return false }
        return idx > 0
    }

    func indentTask(id: String) {
        guard canIndentTask(id: id),
              let task = index.taskByID[id] else { return }
        let listTasks = activeTasks(in: task.effectiveListID)
        let topLevel = listTasks.filter { $0.effectiveParentID == nil }
        guard let idx = topLevel.firstIndex(where: { $0.id == id }), idx > 0 else { return }
        let newParent = topLevel[idx - 1]
        let existingKids = listTasks.filter { $0.effectiveParentID == newParent.id }
        let nextRank = (existingKids.map(\.rank).max() ?? newParent.rank) + 100

        MacHaptics.align()
        collapsedParentIDs.remove(newParent.id)
        patchTask(id: id, rescheduleNotifications: false, resort: true) { t, now in
            t.parentId = newParent.id
            t.rank = nextRank
            t.stamps?["parentId"] = now
            t.stamps?["rank"] = now
        }
        selectedTaskID = id
    }

    func canOutdentTask(id: String) -> Bool {
        guard let task = index.taskByID[id],
              !task.isDone else { return false }
        return task.effectiveParentID != nil
    }

    func outdentTask(id: String) {
        guard let task = index.taskByID[id],
              !task.isDone,
              let oldParentID = task.effectiveParentID else { return }
        let listTasks = activeTasks(in: task.effectiveListID)
        let topLevel = listTasks.filter { $0.effectiveParentID == nil }
        let newRank: Double
        if let pIdx = topLevel.firstIndex(where: { $0.id == oldParentID }) {
            let parentRank = topLevel[pIdx].rank
            if pIdx + 1 < topLevel.count {
                let nextRank = topLevel[pIdx + 1].rank
                newRank = nextRank > parentRank ? (parentRank + nextRank) / 2.0 : parentRank + 500
            } else {
                newRank = (liveTasks.map(\.rank).max() ?? parentRank) + 1000
            }
        } else {
            newRank = (liveTasks.map(\.rank).max() ?? 0) + 1000
        }

        MacHaptics.align()
        patchTask(id: id, rescheduleNotifications: false, resort: true) { t, now in
            t.parentId = nil
            t.rank = newRank
            t.stamps?["parentId"] = now
            t.stamps?["rank"] = now
        }
        selectedTaskID = id
    }

    var canIndentSelectedTask: Bool {
        guard let id = activeActionTaskID else { return false }
        return canIndentTask(id: id)
    }

    var canOutdentSelectedTask: Bool {
        guard let id = activeActionTaskID else { return false }
        return canOutdentTask(id: id)
    }

    func indentSelectedTask() {
        guard let id = activeActionTaskID else { return }
        indentTask(id: id)
    }

    func outdentSelectedTask() {
        guard let id = activeActionTaskID else { return }
        outdentTask(id: id)
    }

    var canCreateSubtaskForActiveTask: Bool {
        guard let id = activeActionTaskID,
              let task = editableTask(id: id),
              !task.isDone else {
            return false
        }
        return true
    }

    @discardableResult
    func createSubtask(for taskID: String) -> TaskItem? {
        if editingTaskID == taskID {
            flushPendingSave(id: taskID)
            applyQuickSyntaxIfNeeded(id: taskID)
        }
        guard let task = index.taskByID[taskID], !task.isDone else { return nil }
        let targetParentID = task.effectiveParentID ?? task.id
        let listID = index.taskByID[targetParentID]?.effectiveListID ?? task.effectiveListID
        MacHaptics.tap()
        return createInlineTask(in: listID, parentID: targetParentID)
    }

    func createSubtaskForActiveTask() {
        guard let id = activeActionTaskID else { return }
        _ = createSubtask(for: id)
    }

    var canDeleteActiveTask: Bool {
        !selectedTaskIDs.isEmpty || activeActionTaskID != nil
    }

    func deleteActiveTask() {
        if selectedTaskIDs.count > 1 {
            batchDelete()
            return
        }
        guard let id = activeActionTaskID else { return }
        let ordered = visibleOrderedTaskIDs
        let childIDs = Set(liveTasks.filter { $0.effectiveParentID == id }.map(\.id))
        let removed = childIDs.union([id])
        var nextSelection: String?
        if let idx = ordered.firstIndex(of: id) {
            nextSelection = ordered[(idx + 1)...].first { !removed.contains($0) }
                ?? ordered[..<idx].last { !removed.contains($0) }
        }
        let wasEditing = (editingTaskID == id)
        deleteTask(id: id)
        if wasEditing {
            NSApp.keyWindow?.makeFirstResponder(nil)
        }
        selectedTaskID = nextSelection
    }

    var visibleOrderedTaskIDs: [String] {
        if isSearching {
            return orderedHierarchy(from: globalSearchResults).map(\.id)
        }
        let showDone = showCompletedInSection
        var ids: [String] = []
        switch section {
        case .all:
            for list in liveLists {
                ids.append(contentsOf: orderedHierarchy(from: activeTasks(in: list.id), includeCompletedChildren: showDone).map(\.id))
            }
        case .today:
            ids = orderedHierarchy(from: todayTasks, includeCompletedChildren: showDone).map(\.id)
        case .scheduled:
            let items = scheduledTasks
            let grouped = Dictionary(grouping: items) { DateHelper.scheduledGroupTitle(for: $0.dueAt) }
            let orderedKeys = items.reduce(into: [String]()) { acc, item in
                let k = DateHelper.scheduledGroupTitle(for: item.dueAt)
                if !acc.contains(k) { acc.append(k) }
            }
            for day in orderedKeys {
                ids.append(contentsOf: orderedHierarchy(from: grouped[day] ?? [], includeCompletedChildren: showDone).map(\.id))
            }
        case .flagged:
            ids = orderedHierarchy(from: flaggedTasks, includeCompletedChildren: showDone).map(\.id)
        case .completed:
            let items = completedTasks
            let grouped = Dictionary(grouping: items) { DateHelper.completedGroupTitle(for: $0.completedAt) }
            let orderedKeys = items.reduce(into: [String]()) { acc, item in
                let k = DateHelper.completedGroupTitle(for: item.completedAt)
                if !acc.contains(k) { acc.append(k) }
            }
            for day in orderedKeys {
                ids.append(contentsOf: orderedHierarchy(from: grouped[day] ?? []).map(\.id))
            }
        case .list(let listID):
            ids = orderedHierarchy(from: activeTasks(in: listID), includeCompletedChildren: showDone).map(\.id)
        case .allTags:
            ids = orderedHierarchy(from: allTaggedActiveTasks(), includeCompletedChildren: showDone).map(\.id)
        case .tag(let tagID):
            ids = orderedHierarchy(from: activeTasks(forTag: tagID), includeCompletedChildren: showDone).map(\.id)
        }
        if section != .completed && showDone {
            ids.append(contentsOf: orderedHierarchy(from: completedTasksNotUnderActiveParentsForCurrentSection).map(\.id))
        }
        return ids
    }

    func moveSelection(by delta: Int) {
        let ids = visibleOrderedTaskIDs
        guard !ids.isEmpty else { return }
        guard let current = selectedTaskID, let idx = ids.firstIndex(of: current) else {
            selectTask(delta > 0 ? ids.first : ids.last)
            return
        }
        let next = min(max(idx + delta, 0), ids.count - 1)
        selectTask(ids[next])
    }

    // MARK: - Task Mutations (Optimistic + Incremental, Zero Main-Thread Full Reload)

    @discardableResult
    func createInlineTask(
        in listID: String? = nil,
        parentID: String? = nil,
        title: String = "",
        dueAt: String? = nil,
        flagged: Bool = false,
        tagIds: [String] = [],
        focusInline: Bool = true
    ) -> TaskItem {
        let targetListID: String
        if let parentID, let parent = index.taskByID[parentID] {
            targetListID = parent.effectiveListID
            collapsedParentIDs.remove(parentID)
        } else if let listID, !listID.isEmpty {
            targetListID = listID
        } else if case .list(let cur) = section {
            targetListID = cur
        } else {
            targetListID = liveLists.first?.id ?? TaskListItem.defaultID
        }

        let effectiveDue: String? = dueAt ?? (section == .today ? DateHelper.presetDate(daysOffset: 0, hour: 18) : nil)
        let effectiveFlagged = flagged || (section == .flagged)
        var effectiveTags = tagIds
        if case .tag(let tid) = section, !effectiveTags.contains(tid) {
            effectiveTags.append(tid)
        }

        let now = Int64(Date().timeIntervalSince1970 * 1000)
        let nextRank: Double
        if let parentID {
            let kids = activeSubtasks(of: parentID)
            let parentRank = index.taskByID[parentID]?.rank ?? 0
            nextRank = (kids.map(\.rank).max() ?? parentRank) + 100
        } else {
            nextRank = (liveTasks.map(\.rank).max() ?? 0) + 1000
        }
        let item = TaskItem(
            id: "t_\(UUID().uuidString.prefix(12).lowercased())",
            title: title,
            notes: "",
            status: .todo,
            listId: targetListID,
            parentId: parentID,
            flagged: effectiveFlagged,
            priority: 0,
            url: nil,
            subtasks: [],
            tagIds: effectiveTags,
            dueAt: effectiveDue,
            repeatRule: RepeatRule.none,
            attachments: [],
            rank: nextRank,
            completedAt: nil,
            createdAt: now,
            updatedAt: now,
            deleted: false,
            stamps: [
                "title": now, "notes": now, "status": now,
                "listId": now, "parentId": now, "flagged": now, "priority": now,
                "url": now, "subtasks": now, "tagIds": now,
                "dueAt": now, "repeatRule": now, "rank": now, "deleted": now
            ]
        )
        upsertLocalTasks([item], sort: true)
        saveTaskAsync(item)
        refreshSystemChrome(rescheduleNotifications: effectiveDue != nil)
        if focusInline {
            selectedTaskID = item.id
            editingTaskID = item.id
            focusRequest = TaskFocusRequest(taskID: item.id, field: .title)
        }
        return item
    }

    func commitInlineEditIfEmpty(id: String) {
        guard let task = index.taskByID[id] else { return }
        if task.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && task.notes.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && task.subtasks.isEmpty
            && task.attachmentList.isEmpty
            && activeSubtasks(of: id).isEmpty {
            if selectedTaskID == id { selectedTaskID = nil }
            if editingTaskID == id { editingTaskID = nil }
            if inspectorTaskID == id { inspectorTaskID = nil }
            setDeletedBatch([id], deleted: true)
        }
    }

    func patchTask(id: String, rescheduleNotifications: Bool = true, resort: Bool = false, mutate: (inout TaskItem, Int64) -> Void) {
        guard var task = editableTask(id: id) else { return }
        let now = Int64(Date().timeIntervalSince1970 * 1000)
        if task.stamps == nil { task.stamps = [:] }
        mutate(&task, now)
        task.updatedAt = now
        if task.dueAt == nil || task.dueAt?.isEmpty == true {
            task.dueAt = nil
            task.repeatRule = RepeatRule.none
            task.stamps?["repeatRule"] = now
        }
        pendingSaves.removeValue(forKey: id)?.cancel()
        pendingDrafts.removeValue(forKey: id)
        if resort {
            upsertLocalTasks([task], sort: true)
        } else {
            publishDraft(task)
        }
        saveTaskAsync(task)
        refreshSystemChrome(rescheduleNotifications: rescheduleNotifications)
    }

    func debouncedPatchTask(id: String, mutate: (inout TaskItem, Int64) -> Void) {
        guard var task = editableTask(id: id) else { return }
        let now = Int64(Date().timeIntervalSince1970 * 1000)
        if task.stamps == nil { task.stamps = [:] }
        mutate(&task, now)
        task.updatedAt = now
        // Keep drafts out of the observable task list so typing does not rebuild
        // every row (and the inspector popover) on each keystroke.
        pendingDrafts[id] = task
        let snapshot = task
        pendingSaves.removeValue(forKey: id)?.cancel()
        pendingSaves[id] = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 300_000_000)
            guard !Task.isCancelled, let self else { return }
            self.pendingDrafts.removeValue(forKey: id)
            self.publishDraft(snapshot)
            self.saveTaskAsync(snapshot)
            self.pendingSaves.removeValue(forKey: id)
        }
    }

    func toggleFlag(id: String) {
        MacHaptics.tap()
        patchTask(id: id, rescheduleNotifications: false) { t, now in
            t.flagged = !t.isFlagged
            t.stamps?["flagged"] = now
        }
    }

    func setPriority(id: String, priority: TaskPriority) {
        patchTask(id: id, rescheduleNotifications: false) { t, now in
            t.priority = priority.rawValue
            t.stamps?["priority"] = now
        }
    }

    func moveTaskToList(id: String, listID: String) {
        guard let task = index.taskByID[id] else { return }
        let children = liveTasks.filter { $0.effectiveParentID == id }
        patchTask(id: id, rescheduleNotifications: false) { t, now in
            t.listId = listID
            t.stamps?["listId"] = now
            if t.effectiveParentID != nil && task.effectiveListID != listID {
                t.parentId = nil
                t.stamps?["parentId"] = now
            }
        }
        for child in children {
            patchTask(id: child.id, rescheduleNotifications: false) { c, now in
                c.listId = listID
                c.stamps?["listId"] = now
            }
        }
    }

    func toggleComplete(id: String, forceDone: Bool? = nil) {
        flushPendingSave(id: id)
        guard let task = index.taskByID[id] else { return }
        pendingSaves.removeValue(forKey: id)?.cancel()
        let nextDone = forceDone ?? !task.isDone
        if nextDone && editingTaskID == id { editingTaskID = nil }
        if nextDone && selectedTaskID == id { selectedTaskID = nil }

        // Optimistic local state update for instant responsiveness
        var optimistic = task
        let now = Int64(Date().timeIntervalSince1970 * 1000)
        optimistic.status = nextDone ? .done : .todo
        optimistic.completedAt = nextDone ? now : 0
        optimistic.updatedAt = now
        if optimistic.stamps == nil { optimistic.stamps = [:] }
        optimistic.stamps?["status"] = now
        optimistic.stamps?["completedAt"] = now
        upsertLocalTasks([optimistic], sort: true)
        refreshSystemChrome(rescheduleNotifications: true)

        coreWriteQueue.async { [weak self] in
            let saved = CoreBridge.shared.completeTask(id: id, done: nextDone)
            let spawnedIDs = nextDone ? saved.filter { $0.id != id }.map(\.id) : []
            Task { @MainActor [weak self] in
                guard let self else { return }
                if !saved.isEmpty {
                    self.upsertLocalTasks(saved, sort: true)
                    self.refreshSystemChrome(rescheduleNotifications: true)
                }
                if nextDone {
                    let titleLabel = task.title.isEmpty ? "未命名提醒" : task.title
                    self.pushUndo(
                        message: "已完成「\(titleLabel)」",
                        undo: { [weak self] in
                            guard let self else { return }
                            self.applyCompleteUndo(id: id, spawnedIDs: spawnedIDs)
                        },
                        redo: { [weak self] in
                            self?.toggleComplete(id: id, forceDone: true)
                        }
                    )
                }
            }
        }
    }

    private func applyCompleteUndo(id: String, spawnedIDs: [String]) {
        if !spawnedIDs.isEmpty {
            setDeletedBatch(spawnedIDs, deleted: true)
        }
        coreWriteQueue.async { [weak self] in
            let saved = CoreBridge.shared.completeTask(id: id, done: false)
            Task { @MainActor [weak self] in
                guard let self else { return }
                if !saved.isEmpty {
                    self.upsertLocalTasks(saved, sort: true)
                    self.refreshSystemChrome(rescheduleNotifications: true)
                }
            }
        }
    }

    func clearCompletedForCurrentSection() {
        let listFilter: String?
        if case .list(let id) = section {
            listFilter = id
        } else {
            listFilter = nil
        }
        coreWriteQueue.async { [weak self] in
            let cleared = CoreBridge.shared.clearCompleted(listID: listFilter)
            guard !cleared.isEmpty else { return }
            let clearedIDs = cleared.map(\.id)
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.upsertLocalTasks(cleared, sort: true)
                self.refreshSystemChrome(rescheduleNotifications: true)
                self.pushUndo(
                    message: "已清除 \(cleared.count) 项已完成提醒",
                    undo: { [weak self] in self?.setDeletedBatch(clearedIDs, deleted: false) },
                    redo: { [weak self] in self?.setDeletedBatch(clearedIDs, deleted: true) }
                )
            }
        }
    }

    func deleteTask(id: String) {
        guard let task = index.taskByID[id] else { return }
        let childIDs = liveTasks.filter { $0.effectiveParentID == id }.map(\.id)
        let allDeletedIDs = [id] + childIDs
        setDeletedBatch(allDeletedIDs, deleted: true)
        MacHaptics.tap()
        let suffix = childIDs.isEmpty ? "" : "及 \(childIDs.count) 项子任务"
        pushUndo(
            message: "已删除「\(task.title.isEmpty ? "未命名提醒" : task.title)」\(suffix)",
            undo: { [weak self] in self?.setDeletedBatch(allDeletedIDs, deleted: false) },
            redo: { [weak self] in self?.setDeletedBatch(allDeletedIDs, deleted: true) }
        )
    }

    func snoozeTask(id: String, hours: Int) {
        let next = Date().addingTimeInterval(TimeInterval(hours * 3600))
        let formatted = DateHelper.formatDue(next)
        patchTask(id: id) { t, now in
            t.dueAt = formatted
            t.stamps?["dueAt"] = now
        }
    }

    // MARK: - Lists

    func createList(name: String, color: ListColor, icon: ListIcon) {
        let clean = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { return }
        let now = Int64(Date().timeIntervalSince1970 * 1000)
        let order = (liveLists.map(\.order).max() ?? -1) + 1
        let list = TaskListItem(
            id: "list_\(UUID().uuidString.prefix(8).lowercased())",
            name: clean,
            color: color.rawValue,
            icon: icon.rawValue,
            order: order,
            updatedAt: now,
            deleted: false
        )
        upsertLocalLists([list])
        section = .list(list.id)
        coreWriteQueue.async {
            _ = CoreBridge.shared.saveList(list)
        }
    }

    func updateList(_ list: TaskListItem) {
        var copy = list
        copy.updatedAt = Int64(Date().timeIntervalSince1970 * 1000)
        upsertLocalLists([copy])
        coreWriteQueue.async {
            _ = CoreBridge.shared.saveList(copy)
        }
    }

    func deleteList(id: String) {
        guard liveLists.count > 1 else { return }
        let now = Int64(Date().timeIntervalSince1970 * 1000)
        if var l = lists.first(where: { $0.id == id }) {
            l.deleted = true
            l.updatedAt = now
            upsertLocalLists([l])
        }
        let affected = liveTasks.filter { $0.effectiveListID == id }.map(\.id)
        if !affected.isEmpty {
            setDeletedBatch(affected, deleted: true)
        }
        if case .list(let cur) = section, cur == id {
            section = .all
        }
        coreWriteQueue.async {
            CoreBridge.shared.deleteList(id: id)
        }
    }

    // MARK: - Attachments

    func attachImage(to taskID: String, data: Data, ext: String = "png") {
        coreWriteQueue.async { [weak self] in
            let name = CoreBridge.shared.saveAsset(data: data, ext: ext)
            guard !name.isEmpty else { return }
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.patchTask(id: taskID, rescheduleNotifications: false) { t, now in
                    var list = t.attachmentList
                    guard list.count < 6, !list.contains(name) else { return }
                    list.append(name)
                    t.attachments = list
                    t.stamps?["attachments"] = now
                }
            }
        }
    }

    func removeAttachment(from taskID: String, name: String) {
        patchTask(id: taskID, rescheduleNotifications: false) { t, now in
            t.attachments = t.attachmentList.filter { $0 != name }
            t.stamps?["attachments"] = now
        }
    }

    func assetURL(for name: String) -> URL? {
        let p = bridge.assetPath(name: name)
        return p.isEmpty ? nil : URL(fileURLWithPath: p)
    }

    // MARK: - Tags

    func createTag(label: String, hue: TagHue = .blue) {
        let clean = label.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { return }
        let now = Int64(Date().timeIntervalSince1970 * 1000)
        let order = (liveTags.map(\.order).max() ?? -1) + 1
        let tag = TagItem(
            id: "tag_\(UUID().uuidString.prefix(8).lowercased())",
            label: clean,
            hue: hue,
            order: order,
            updatedAt: now,
            deleted: false
        )
        upsertLocalTags([tag])
        coreWriteQueue.async {
            _ = CoreBridge.shared.saveTag(tag)
        }
    }

    func updateTag(_ tag: TagItem) {
        var copy = tag
        copy.updatedAt = Int64(Date().timeIntervalSince1970 * 1000)
        upsertLocalTags([copy])
        coreWriteQueue.async {
            _ = CoreBridge.shared.saveTag(copy)
        }
    }

    func deleteTag(id: String) {
        let now = Int64(Date().timeIntervalSince1970 * 1000)
        if var tg = tags.first(where: { $0.id == id }) {
            tg.deleted = true
            tg.updatedAt = now
            upsertLocalTags([tg])
        }
        var updatedTasks: [TaskItem] = []
        for var t in liveTasks where t.tagIds.contains(id) {
            t.tagIds.removeAll { $0 == id }
            t.updatedAt = now
            if t.stamps == nil { t.stamps = [:] }
            t.stamps?["tagIds"] = now
            updatedTasks.append(t)
        }
        if !updatedTasks.isEmpty {
            upsertLocalTasks(updatedTasks)
        }
        if case .tag(let active) = section, active == id {
            section = .all
        }
        coreWriteQueue.async {
            CoreBridge.shared.deleteTag(id: id)
        }
    }

    // MARK: - Sync & Export

    func refreshSyncStatus() {
        syncStatus = bridge.syncStatus()
    }

    func generatePairingCode() {
        _ = bridge.generatePairingCode()
        syncStatus = bridge.syncStatus()
    }

    func pairWithPeer(ip: String, port: Int = 8787, code: String, completion: @escaping (Result<PairedPeer, Error>) -> Void) {
        isSyncing = true
        let trimmedIP = ip.trimmingCharacters(in: .whitespacesAndNewlines)
        let digits = code.filter(\.isNumber)
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let res = CoreBridge.shared.pairWithPeer(ip: trimmedIP, port: port, code: digits)
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.isSyncing = false
                self.syncStatus = self.bridge.syncStatus()
                if let peer = res.peer {
                    completion(.success(peer))
                } else {
                    completion(.failure(NSError(domain: "Sync", code: 1, userInfo: [NSLocalizedDescriptionKey: res.error ?? "配对失败"])))
                }
            }
        }
    }

    func deletePairedPeer(deviceID: String) {
        bridge.deletePairedPeer(deviceID: deviceID)
        syncStatus = bridge.syncStatus()
    }

    func syncWithPeer(deviceID: String, completion: ((String?) -> Void)? = nil) {
        isSyncing = true
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let err = CoreBridge.shared.syncWithPeer(deviceID: deviceID)
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.isSyncing = false
                self.reload()
                self.syncStatus = self.bridge.syncStatus()
                completion?(err)
            }
        }
    }

    func syncNow() {
        coreWriteQueue.async { [weak self] in
            CoreBridge.shared.syncNow()
            let st = CoreBridge.shared.syncStatus()
            Task { @MainActor [weak self] in
                self?.syncStatus = st
            }
        }
    }

    func loadCloudSyncConfig() -> CloudSyncConfig {
        bridge.getCloudSyncConfig()
    }

    func saveCloudSyncConfig(_ config: CloudSyncConfig, completion: @escaping (Result<CloudSyncConfig, Error>) -> Void) {
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let res = CoreBridge.shared.saveCloudSyncConfig(config)
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.syncStatus = self.bridge.syncStatus()
                if let saved = res.config {
                    completion(.success(saved))
                } else {
                    completion(.failure(NSError(domain: "CloudSync", code: 1, userInfo: [NSLocalizedDescriptionKey: res.error ?? "保存配置失败"])))
                }
            }
        }
    }

    func testCloudSync(_ config: CloudSyncConfig, completion: @escaping (String?) -> Void) {
        DispatchQueue.global(qos: .userInitiated).async {
            let err = CoreBridge.shared.testCloudSync(config)
            Task { @MainActor in
                completion(err)
            }
        }
    }

    func syncCloudNow(completion: ((String?) -> Void)? = nil) {
        isSyncing = true
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let err = CoreBridge.shared.syncCloudNow()
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.isSyncing = false
                self.reload()
                self.syncStatus = self.bridge.syncStatus()
                completion?(err)
            }
        }
    }

    var syncBadgeInfo: (color: Color, label: String, detail: String) {
        if isSyncing || (syncStatus.cloud?.syncing == true) {
            return (NavTheme.accentBlue, "同步中…", syncStatus.cloud?.syncing == true ? "正在通过 Cloudflare R2 同步" : "正在与局域网设备同步")
        }
        if let err = syncStatus.lastError, !err.isEmpty {
            return (NavTheme.danger, "同步异常", err)
        }
        if let cerr = syncStatus.cloud?.lastError, !cerr.isEmpty, syncStatus.cloud?.enabled == true {
            return (NavTheme.danger, "云同步异常", cerr)
        }
        let onlinePaired = syncStatus.pairedPeers.filter(\.online).count
        let cloudEnabled = syncStatus.cloud?.enabled == true
        if !syncStatus.pairedPeers.isEmpty || cloudEnabled {
            if syncStatus.syncedAt > 0 {
                let f = DateFormatter()
                f.dateFormat = "HH:mm"
                let t = f.string(from: Date(timeIntervalSince1970: Double(syncStatus.syncedAt) / 1000.0))
                if onlinePaired > 0 {
                    return (NavTheme.successGreen, "已同步 · \(t)", "\(onlinePaired) 台局域网设备在线")
                }
                if cloudEnabled {
                    return (NavTheme.successGreen, "云端已同步 · \(t)", "局域网离线时自动走 R2 兜底")
                }
                return (NavTheme.successGreen.opacity(0.75), "已同步 · \(t)", "已配对设备当前离线")
            }
            if onlinePaired > 0 {
                return (NavTheme.successGreen, "\(onlinePaired) 台在线", "点击立即同步")
            }
            if cloudEnabled {
                return (NavTheme.accentBlue, "云同步已就绪", "局域网优先 · 离线走 R2")
            }
            return (.gray, "已配对 · 离线", "等待设备加入同一 Wi-Fi")
        }
        if !syncStatus.discoveredPeers.isEmpty {
            return (NavTheme.flaggedOrange, "发现 \(syncStatus.discoveredPeers.count) 台设备", "点击前往配对")
        }
        return (syncStatus.running ? NavTheme.accentBlue : .gray, "未配对", "点击配置局域网或 R2 云同步")
    }

    func importJSON(_ raw: String) {
        bridge.importJSON(raw)
        reload()
        showToast(message: "已合并剪贴板中的 JSON 数据")
    }

    func copyMarkdownExport() {
        let md = bridge.exportMarkdown()
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(md, forType: .string)
        showToast(message: "已复制 Markdown 导出内容到剪贴板")
    }

    // MARK: - Multi-Step Undo / Redo & System Chrome

    private func showToast(message: String) {
        undoTimer?.invalidate()
        undoBanner = UndoAction(message: message, perform: {}, redo: nil)
        scheduleUndoBannerDismiss()
    }

    private func pushUndo(message: String, undo: @escaping () -> Void, redo: (() -> Void)? = nil) {
        let action = UndoAction(message: message, perform: undo, redo: redo)
        undoStack.append(action)
        if undoStack.count > maxUndoDepth {
            undoStack.removeFirst(undoStack.count - maxUndoDepth)
        }
        redoStack.removeAll()
        undoTimer?.invalidate()
        undoBanner = action
        scheduleUndoBannerDismiss()
    }

    private func scheduleUndoBannerDismiss() {
        undoTimer?.invalidate()
        undoTimer = Timer.scheduledTimer(withTimeInterval: 5.0, repeats: false) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.undoBanner = nil
            }
        }
    }

    func triggerUndo() {
        undoTimer?.invalidate()
        undoBanner = nil
        guard let action = undoStack.popLast() else { return }
        action.perform()
        if action.redo != nil {
            redoStack.append(action)
            if redoStack.count > maxUndoDepth {
                redoStack.removeFirst(redoStack.count - maxUndoDepth)
            }
        }
        MacHaptics.tap()
        showToast(message: "已撤销（剩余 \(undoStack.count) 步）")
    }

    func triggerRedo() {
        undoTimer?.invalidate()
        undoBanner = nil
        guard let action = redoStack.popLast(), let redo = action.redo else { return }
        redo()
        undoStack.append(action)
        MacHaptics.tap()
        showToast(message: "已重做")
    }

    func dismissUndo() {
        undoTimer?.invalidate()
        undoBanner = nil
    }

    func refreshNotificationStatus() {
        notifications.queryStatus { [weak self] state in
            Task { @MainActor [weak self] in
                self?.notificationState = state
            }
        }
    }

    func requestNotificationPermission() {
        NSApp.activate(ignoringOtherApps: true)
        notifications.requestPermission { [weak self] state, shouldOpenSettings in
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.notificationState = state
                self.refreshSystemChrome()
                if shouldOpenSettings {
                    self.openSystemNotificationSettings()
                }
            }
        }
    }

    func openSystemNotificationSettings() {
        let bundleID = Bundle.main.bundleIdentifier ?? "com.lele.todo"
        let candidates = [
            "x-apple.systempreferences:com.apple.Notifications-Settings.extension?id=\(bundleID)",
            "x-apple.systempreferences:com.apple.Notifications-Settings.extension",
            "x-apple.systempreferences:com.apple.preference.notifications"
        ]
        for raw in candidates {
            if let url = URL(string: raw), NSWorkspace.shared.open(url) {
                return
            }
        }
    }

    func sendTestNotification() {
        notifications.sendTest()
        showToast(message: "已发送测试通知，2 秒后送达")
    }

    private func refreshSystemChrome(rescheduleNotifications: Bool = true) {
        let count = todayCount
        let nextBadge: String? = count == 0 ? nil : (count > 99 ? "99+" : "\(count)")
        if nextBadge != lastDockBadge {
            lastDockBadge = nextBadge
            NSApplication.shared.dockTile.badgeLabel = nextBadge
        }
        if rescheduleNotifications {
            notificationDebounceTask?.cancel()
            let snapshotTasks = liveTasks
            let lead = leadReminderMinutes
            notificationDebounceTask = Task { [weak self] in
                try? await Task.sleep(nanoseconds: 800_000_000)
                guard !Task.isCancelled, let self else { return }
                self.notifications.reschedule(tasks: snapshotTasks, leadMinutes: lead)
                self.refreshNotificationStatus()
            }
        }
    }
}

// MARK: - Native macOS Notification Center

final class NotificationManager: NSObject, UNUserNotificationCenterDelegate {
    static let shared = NotificationManager()
    private let categoryID = "todo.reminder"
    private var onComplete: ((String) -> Void)?
    private var onSnooze: ((String) -> Void)?
    private var onOpen: ((String) -> Void)?

    func setup(
        onComplete: @escaping (String) -> Void,
        onSnooze: @escaping (String) -> Void,
        onOpen: @escaping (String) -> Void
    ) {
        guard Bundle.main.bundleIdentifier != nil else { return }
        self.onComplete = onComplete
        self.onSnooze = onSnooze
        self.onOpen = onOpen

        let center = UNUserNotificationCenter.current()
        center.delegate = self
        let doneAction = UNNotificationAction(identifier: "done", title: "完成")
        let snoozeAction = UNNotificationAction(identifier: "snooze", title: "推迟 1 小时")
        let category = UNNotificationCategory(
            identifier: categoryID,
            actions: [doneAction, snoozeAction],
            intentIdentifiers: []
        )
        center.setNotificationCategories([category])
    }

    func queryStatus(completion: @escaping (NotificationPermissionState) -> Void) {
        guard Bundle.main.bundleIdentifier != nil else {
            completion(.unsupported)
            return
        }
        UNUserNotificationCenter.current().getNotificationSettings { settings in
            switch settings.authorizationStatus {
            case .authorized, .provisional, .ephemeral:
                completion(.authorized)
            case .denied:
                completion(.denied)
            default:
                completion(.unknown)
            }
        }
    }

    func requestPermission(completion: @escaping (NotificationPermissionState, Bool) -> Void) {
        guard Bundle.main.bundleIdentifier != nil else {
            completion(.unsupported, true)
            return
        }
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound, .badge]) { granted, error in
            if granted {
                completion(.authorized, false)
            } else {
                completion(error != nil ? .unknown : .denied, true)
            }
        }
    }

    func sendTest() {
        guard Bundle.main.bundleIdentifier != nil else { return }
        let content = UNMutableNotificationContent()
        content.title = "TODO 通知测试"
        content.body = "通知权限已正常生效，到期提醒会准时送达。"
        content.sound = .default
        let trigger = UNTimeIntervalNotificationTrigger(timeInterval: 2, repeats: false)
        let req = UNNotificationRequest(identifier: "todo.test.\(UUID().uuidString)", content: content, trigger: trigger)
        UNUserNotificationCenter.current().add(req)
    }

    func reschedule(tasks: [TaskItem], leadMinutes: Int = 0) {
        guard Bundle.main.bundleIdentifier != nil else { return }
        let center = UNUserNotificationCenter.current()
        center.removeAllPendingNotificationRequests()
        let now = Date()
        for task in tasks where !task.isDone {
            guard let due = DateHelper.parseDue(task.dueAt) else { continue }
            let interval = due.timeIntervalSince(now)
            if interval > 1 {
                let content = UNMutableNotificationContent()
                content.title = task.title.isEmpty ? "提醒到期" : task.title
                content.body = task.notes.isEmpty ? "设定的提醒时间到了" : task.notes
                content.sound = .default
                content.categoryIdentifier = categoryID

                let trigger = UNTimeIntervalNotificationTrigger(timeInterval: interval, repeats: false)
                let req = UNNotificationRequest(identifier: "nav.\(task.id)", content: content, trigger: trigger)
                center.add(req)
            }

            if leadMinutes > 0 {
                let earlyInterval = interval - TimeInterval(leadMinutes * 60)
                if earlyInterval > 1 {
                    let early = UNMutableNotificationContent()
                    early.title = "即将到期：\(task.title.isEmpty ? "未命名提醒" : task.title)"
                    early.body = "距离截止还有 \(leadMinutes) 分钟"
                    early.sound = .default
                    early.categoryIdentifier = categoryID

                    let trigger = UNTimeIntervalNotificationTrigger(timeInterval: earlyInterval, repeats: false)
                    let req = UNNotificationRequest(identifier: "nav.\(task.id).pre", content: early, trigger: trigger)
                    center.add(req)
                }
            }
        }
    }

    func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        willPresent notification: UNNotification
    ) async -> UNNotificationPresentationOptions {
        [.banner, .list, .sound]
    }

    func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        didReceive response: UNNotificationResponse
    ) async {
        let rawId = response.notification.request.identifier
            .replacingOccurrences(of: "nav.", with: "")
            .replacingOccurrences(of: ".pre", with: "")
        await MainActor.run {
            switch response.actionIdentifier {
            case "done": onComplete?(rawId)
            case "snooze": onSnooze?(rawId)
            case UNNotificationDefaultActionIdentifier: onOpen?(rawId)
            default: break
            }
        }
    }
}
