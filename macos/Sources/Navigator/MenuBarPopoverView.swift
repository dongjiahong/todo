import AppKit
import SwiftUI

/// Viewing-first macOS menu bar popover showing up to the first 10 active TODOs from "全部".
struct MenuBarPopoverView: View {
    @Bindable var store: NavigatorStore
    @Environment(\.openWindow) private var openWindow

    @State private var showQuickAdd: Bool = false
    @State private var quickTitle: String = ""
    @State private var selectedListID: String = TaskListItem.defaultID
    @State private var quickAddDueToday: Bool = false
    @State private var headerAddHovered: Bool = false
    @State private var footerOpenHovered: Bool = false
    @State private var footerMoreHovered: Bool = false
    @FocusState private var quickAddFocused: Bool

    private let maxVisibleCount = 10
    private let popoverWidth: CGFloat = 384

    private struct MenuBarRowEntry: Identifiable {
        let task: TaskItem
        let isSubtask: Bool
        var id: String { task.id }
    }

    /// Active tasks ordered consistently with the main window's "全部" section
    /// (list order -> top-level tasks by rank/createdAt with their active subtasks nested beneath).
    private var orderedAllActiveEntries: [MenuBarRowEntry] {
        var result: [MenuBarRowEntry] = []
        for list in store.liveLists {
            let listTasks = store.activeTasks(in: list.id)
            let idSet = Set(listTasks.map(\.id))
            var childrenByParent: [String: [TaskItem]] = [:]
            var childIDs = Set<String>()
            for task in listTasks {
                if let pid = task.effectiveParentID, pid != task.id, idSet.contains(pid) {
                    childrenByParent[pid, default: []].append(task)
                    childIDs.insert(task.id)
                }
            }
            let topLevel = listTasks.filter { !childIDs.contains($0.id) }
            for parent in topLevel {
                result.append(MenuBarRowEntry(task: parent, isSubtask: false))
                if let kids = childrenByParent[parent.id] {
                    for kid in kids {
                        result.append(MenuBarRowEntry(task: kid, isSubtask: true))
                    }
                }
            }
        }
        return result
    }

    private var selectedList: TaskListItem {
        store.list(for: selectedListID)
    }

    private var parsedPreview: QuickParseResult {
        QuickTitleParser.parse(quickTitle, tags: store.liveTags)
    }

    var body: some View {
        let allEntries = orderedAllActiveEntries
        let totalCount = allEntries.count
        let visibleEntries = Array(allEntries.prefix(maxVisibleCount))
        let remainingCount = max(totalCount - visibleEntries.count, 0)

        VStack(alignment: .leading, spacing: 0) {
            headerBar(totalCount: totalCount, visibleCount: visibleEntries.count)

            hairline

            if showQuickAdd {
                quickAddBar
                hairline
            }

            if visibleEntries.isEmpty {
                emptyStateView
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .center)
            } else {
                ScrollView(.vertical, showsIndicators: true) {
                    VStack(alignment: .leading, spacing: 0) {
                        ForEach(Array(visibleEntries.enumerated()), id: \.element.id) { idx, entry in
                            MenuBarTaskRow(
                                task: entry.task,
                                store: store,
                                isSubtask: entry.isSubtask,
                                showListBadge: store.liveLists.count > 1,
                                onOpen: {
                                    openMainWindow(selecting: entry.task)
                                }
                            )
                            if idx < visibleEntries.count - 1 {
                                Rectangle()
                                    .fill(Color.primary.opacity(0.06))
                                    .frame(height: 1)
                                    .padding(.leading, entry.isSubtask ? 52 : 36)
                                    .padding(.trailing, 12)
                            }
                        }
                    }
                    .padding(.horizontal, 8)
                    .padding(.vertical, 6)
                    .frame(maxWidth: .infinity, alignment: .topLeading)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            }

            if let undo = store.undoBanner {
                hairline
                undoStrip(undo)
            }

            hairline

            footerBar(totalCount: totalCount, remainingCount: remainingCount)
        }
        .frame(width: popoverWidth, height: visibleEntries.isEmpty ? 240 : 480, alignment: .top)
        .background(Color(nsColor: .windowBackgroundColor))
        .preferredColorScheme(store.appearance.colorScheme)
        .onAppear {
            syncSelectedList()
        }
        .onChange(of: showQuickAdd) { _, expanded in
            if expanded {
                syncSelectedList()
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.04) {
                    quickAddFocused = true
                }
            } else {
                quickAddFocused = false
            }
        }
    }

    // MARK: - Header

    private func headerBar(totalCount: Int, visibleCount: Int) -> some View {
        HStack(spacing: 8) {
            Text("全部待办")
                .font(.system(size: 13.5, weight: .semibold))
                .foregroundStyle(.primary)

            Text(totalCount > maxVisibleCount ? "\(visibleCount)/\(totalCount)" : "\(totalCount)")
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(.secondary)
                .monospacedDigit()
                .padding(.horizontal, 6)
                .padding(.vertical, 2)
                .background(
                    Capsule(style: .continuous)
                        .fill(Color.primary.opacity(0.06))
                )

            Spacer()

            Button {
                withAnimation(.easeOut(duration: 0.16)) {
                    showQuickAdd.toggle()
                }
            } label: {
                Image(systemName: "plus")
                    .font(.system(size: 12.5, weight: .medium))
                    .foregroundStyle(showQuickAdd ? NavTheme.accentBlue : .secondary)
                    .rotationEffect(.degrees(showQuickAdd ? 45 : 0))
                    .frame(width: 24, height: 24)
                    .background(
                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                            .fill(
                                showQuickAdd
                                    ? NavTheme.accentBlue.opacity(0.12)
                                    : (headerAddHovered ? Color.primary.opacity(0.06) : Color.clear)
                            )
                    )
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .onHover { headerAddHovered = $0 }
            .help(showQuickAdd ? "收起快速新建" : "快速新建待办")
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
    }

    // MARK: - Collapsible Quick Add

    private var quickAddBar: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Menu {
                    ForEach(store.liveLists) { list in
                        Button {
                            selectedListID = list.id
                        } label: {
                            if list.id == selectedListID {
                                Label(list.name, systemImage: "checkmark")
                            } else {
                                Text(list.name)
                            }
                        }
                    }
                } label: {
                    HStack(spacing: 4) {
                        Circle()
                            .fill(selectedList.swiftUIColor)
                            .frame(width: 7, height: 7)
                        Image(systemName: "chevron.down")
                            .font(.system(size: 8.5, weight: .semibold))
                            .foregroundStyle(.tertiary)
                    }
                    .padding(.horizontal, 6)
                    .padding(.vertical, 5)
                    .background(
                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                            .fill(Color.primary.opacity(0.05))
                    )
                }
                .menuStyle(.borderlessButton)
                .fixedSize()
                .help("所属列表：\(selectedList.name)")

                TextField("添加待办…（支持 #标签、!1-!3、今天）", text: $quickTitle)
                    .textFieldStyle(.plain)
                    .font(.system(size: 13))
                    .focused($quickAddFocused)
                    .onSubmit { saveQuickTask() }
                    .onExitCommand {
                        withAnimation(.easeOut(duration: 0.16)) {
                            showQuickAdd = false
                        }
                    }

                Button {
                    quickAddDueToday.toggle()
                } label: {
                    Text("今天")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(quickAddDueToday ? NavTheme.accentBlue : .secondary)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 3)
                        .background(
                            RoundedRectangle(cornerRadius: 5, style: .continuous)
                                .fill(quickAddDueToday ? NavTheme.accentBlue.opacity(0.12) : Color.primary.opacity(0.05))
                        )
                }
                .buttonStyle(.plain)
                .help(quickAddDueToday ? "已设为今天到期，点击取消" : "设为今天到期")

                Button {
                    saveQuickTask()
                } label: {
                    Image(systemName: "arrow.up.circle.fill")
                        .font(.system(size: 17))
                        .foregroundStyle(
                            quickTitle.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                                ? Color.secondary.opacity(0.35)
                                : NavTheme.accentBlue
                        )
                }
                .buttonStyle(.plain)
                .disabled(quickTitle.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                .help("添加 (↵)")
            }

            if parsedPreview.priority != nil || parsedPreview.dueAt != nil || !parsedPreview.matchedTagIDs.isEmpty {
                HStack(spacing: 6) {
                    if let p = parsedPreview.priority {
                        Text("\(p.bangPrefix) \(p.label)")
                            .font(.system(size: 10.5, weight: .semibold))
                            .foregroundStyle(NavTheme.scheduledRed)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(NavTheme.scheduledRed.opacity(0.11), in: Capsule())
                    }
                    if let due = parsedPreview.dueAt, let badge = DateHelper.dueBadge(due, settled: false) {
                        Label(badge.text, systemImage: "calendar")
                            .font(.system(size: 10.5, weight: .medium))
                            .foregroundStyle(NavTheme.accentBlue)
                            .monospacedDigit()
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(NavTheme.accentBlue.opacity(0.11), in: Capsule())
                    }
                    ForEach(parsedPreview.matchedTagIDs, id: \.self) { tid in
                        if let tag = store.tag(for: tid) {
                            Text("#\(tag.label)")
                                .font(.system(size: 10.5, weight: .medium))
                                .foregroundStyle(tag.hue.color)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background(tag.hue.color.opacity(0.11), in: Capsule())
                        }
                    }
                }
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .background(Color.primary.opacity(0.025))
    }

    // MARK: - Empty State

    private var emptyStateView: some View {
        VStack(spacing: 8) {
            Image(systemName: "checkmark.circle")
                .font(.system(size: 24, weight: .light))
                .foregroundStyle(.tertiary)

            Text("暂无待办事项")
                .font(.system(size: 13))
                .foregroundStyle(.secondary)

            if !showQuickAdd {
                Button {
                    withAnimation(.easeOut(duration: 0.16)) {
                        showQuickAdd = true
                    }
                } label: {
                    Text("新建一条")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(NavTheme.accentBlue)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 4)
                        .background(
                            RoundedRectangle(cornerRadius: 6, style: .continuous)
                                .fill(NavTheme.accentBlue.opacity(0.1))
                        )
                }
                .buttonStyle(.plain)
                .padding(.top, 2)
            }
        }
        .padding(.vertical, 24)
    }

    // MARK: - Inline Undo Strip

    private func undoStrip(_ undo: UndoAction) -> some View {
        HStack(spacing: 8) {
            Text(undo.message)
                .font(.system(size: 11.5))
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .truncationMode(.tail)
            Spacer()
            Button("撤销") {
                store.triggerUndo()
            }
            .buttonStyle(.plain)
            .font(.system(size: 11.5, weight: .semibold))
            .foregroundStyle(NavTheme.accentBlue)
            Button {
                store.dismissUndo()
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 9.5, weight: .medium))
                    .foregroundStyle(.tertiary)
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
        .background(Color.primary.opacity(0.03))
    }

    // MARK: - Footer

    private func footerBar(totalCount: Int, remainingCount: Int) -> some View {
        HStack(spacing: 8) {
            if remainingCount > 0 {
                Button {
                    openMainWindow(section: .all)
                } label: {
                    Text("还有 \(remainingCount) 项未显示")
                        .font(.system(size: 11.5))
                        .foregroundStyle(footerMoreHovered ? .primary : .secondary)
                        .monospacedDigit()
                }
                .buttonStyle(.plain)
                .onHover { footerMoreHovered = $0 }
            } else if store.todayCount > 0 {
                Button {
                    openMainWindow(section: .today)
                } label: {
                    Text("今日到期 \(store.todayCount) 项")
                        .font(.system(size: 11.5))
                        .foregroundStyle(footerMoreHovered ? NavTheme.accentBlue : .secondary)
                        .monospacedDigit()
                }
                .buttonStyle(.plain)
                .onHover { footerMoreHovered = $0 }
            } else {
                Text(totalCount == 0 ? "全部已完成" : "已显示全部")
                    .font(.system(size: 11.5))
                    .foregroundStyle(.tertiary)
            }

            Spacer()

            Button {
                openMainWindow(section: .all)
            } label: {
                HStack(spacing: 4) {
                    Text("打开主窗口")
                        .font(.system(size: 12, weight: .medium))
                    Image(systemName: "arrow.up.forward")
                        .font(.system(size: 10, weight: .medium))
                }
                .foregroundStyle(footerOpenHovered ? NavTheme.accentBlue : .secondary)
                .padding(.horizontal, 6)
                .padding(.vertical, 3)
                .background(
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill(footerOpenHovered ? Color.primary.opacity(0.05) : Color.clear)
                )
            }
            .buttonStyle(.plain)
            .onHover { footerOpenHovered = $0 }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
    }

    private var hairline: some View {
        Rectangle()
            .fill(Color.primary.opacity(0.07))
            .frame(height: 1)
    }

    // MARK: - Actions

    private func syncSelectedList() {
        if let first = store.liveLists.first,
           !store.liveLists.contains(where: { $0.id == selectedListID }) {
            selectedListID = first.id
        }
    }

    private func saveQuickTask() {
        let clean = quickTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { return }
        let due = quickAddDueToday ? DateHelper.presetDate(daysOffset: 0, hour: 18) : nil
        let saved = store.createInlineTask(in: selectedListID, title: clean, dueAt: due, focusInline: false)
        store.applyQuickSyntaxIfNeeded(id: saved.id)
        MacHaptics.tap()
        quickTitle = ""
    }

    private func openMainWindow(selecting task: TaskItem? = nil, section: NavSection? = nil) {
        if let task {
            store.section = .all
            store.selectTask(task.id)
        } else if let section {
            store.section = section
        }
        NSApp.activate(ignoringOtherApps: true)
        if let win = NSApp.windows.first(where: { $0.canBecomeMain && $0.isVisible }) {
            win.makeKeyAndOrderFront(nil)
        } else if let win = NSApp.windows.first(where: { $0.canBecomeMain }) {
            win.makeKeyAndOrderFront(nil)
        } else {
            openWindow(id: "main")
        }
    }
}

// MARK: - Rich Viewing Row (Zero Layout Shift on Hover)

private struct MenuBarTaskRow: View {
    let task: TaskItem
    @Bindable var store: NavigatorStore
    let isSubtask: Bool
    let showListBadge: Bool
    let onOpen: () -> Void

    @State private var hovered: Bool = false

    private var isCompleting: Bool {
        store.completingTaskIDs.contains(task.id)
    }

    private var list: TaskListItem {
        store.list(for: task.effectiveListID)
    }

    private var dueBadge: (text: String, tone: DueTone)? {
        DateHelper.dueBadge(task.dueAt, settled: task.isDone)
    }

    private var createdLabel: String? {
        DateHelper.createdLabel(task.createdAt)
    }

    private var cleanNotes: String {
        task.notes
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "\n", with: " ")
    }

    private var taskTags: [TagItem] {
        Array(task.tagIds.compactMap { store.tag(for: $0) }.prefix(2))
    }

    private var subtaskProgress: (done: Int, total: Int) {
        isSubtask ? (0, 0) : store.subtaskProgress(of: task.id)
    }

    private var hasMetaRow: Bool {
        dueBadge != nil
            || createdLabel != nil
            || showListBadge
            || !taskTags.isEmpty
            || subtaskProgress.total > 0
            || !task.attachmentList.isEmpty
    }

    var body: some View {
        HStack(alignment: .top, spacing: 8) {
            TaskCheckbox(
                checked: task.isDone || isCompleting,
                tint: list.swiftUIColor,
                size: 15,
                onToggle: { store.toggleCompleteAnimated(id: task.id) }
            )
            .padding(.top, 1)

            VStack(alignment: .leading, spacing: 4) {
                HStack(alignment: .firstTextBaseline, spacing: 4) {
                    if task.taskPriority != .none {
                        Text(task.taskPriority.bangPrefix)
                            .font(.system(size: 12.5, weight: .bold))
                            .foregroundStyle(task.taskPriority == .high ? NavTheme.danger : list.swiftUIColor)
                    }
                    Text(task.title.isEmpty ? "未命名提醒" : task.title)
                        .font(.system(size: 13.5, weight: .medium))
                        .foregroundStyle(isCompleting ? .secondary : .primary)
                        .strikethrough(isCompleting, color: .secondary.opacity(0.6))
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)
                }

                if !cleanNotes.isEmpty {
                    Text(cleanNotes)
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                        .truncationMode(.tail)
                        .multilineTextAlignment(.leading)
                }

                if hasMetaRow {
                    HStack(spacing: 8) {
                        if let badge = dueBadge {
                            HStack(spacing: 3) {
                                Image(systemName: "calendar")
                                    .font(.system(size: 9.5))
                                Text(badge.text)
                                    .font(.system(size: 11, weight: badge.tone == .late ? .medium : .regular))
                                    .monospacedDigit()
                                if task.activeRepeat != .none {
                                    Image(systemName: "repeat")
                                        .font(.system(size: 8.5))
                                }
                            }
                            .foregroundStyle(dueColor(for: badge.tone))
                            .fixedSize()
                        } else if let created = createdLabel {
                            HStack(spacing: 3) {
                                Image(systemName: "clock")
                                    .font(.system(size: 9.5))
                                Text(created)
                                    .font(.system(size: 11))
                                    .monospacedDigit()
                            }
                            .foregroundStyle(.tertiary)
                            .fixedSize()
                        }

                        if showListBadge {
                            HStack(spacing: 4) {
                                Circle()
                                    .fill(list.swiftUIColor)
                                    .frame(width: 5.5, height: 5.5)
                                Text(list.name)
                                    .font(.system(size: 11))
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                            }
                        }

                        ForEach(taskTags) { tag in
                            Text("#\(tag.label)")
                                .font(.system(size: 11, weight: .medium))
                                .foregroundStyle(tag.hue.color.opacity(0.9))
                                .lineLimit(1)
                        }

                        if subtaskProgress.total > 0 {
                            HStack(spacing: 3.5) {
                                MiniProgressRing(done: subtaskProgress.done, total: subtaskProgress.total)
                                Text("\(subtaskProgress.done)/\(subtaskProgress.total)")
                                    .font(.system(size: 10.5, weight: .medium))
                                    .foregroundStyle(.secondary)
                                    .monospacedDigit()
                            }
                            .fixedSize()
                        }

                        if !task.attachmentList.isEmpty {
                            HStack(spacing: 2.5) {
                                Image(systemName: "photo")
                                    .font(.system(size: 9.5))
                                if task.attachmentList.count > 1 {
                                    Text("\(task.attachmentList.count)")
                                        .font(.system(size: 10.5))
                                        .monospacedDigit()
                                }
                            }
                            .foregroundStyle(.tertiary)
                            .fixedSize()
                        }
                    }
                    .padding(.top, 1)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            // Fixed-width trailing action slot so hovering NEVER changes text wrapping or row height.
            HStack(spacing: 4) {
                Button {
                    store.toggleFlag(id: task.id)
                } label: {
                    Image(systemName: task.isFlagged ? "flag.fill" : "flag")
                        .font(.system(size: 11))
                        .foregroundStyle(task.isFlagged ? NavTheme.flaggedOrange : .secondary)
                        .frame(width: 20, height: 20)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .opacity(hovered || task.isFlagged ? 1 : 0)
                .allowsHitTesting(hovered || task.isFlagged)
                .help(task.isFlagged ? "取消旗标" : "添加旗标")

                Button(action: onOpen) {
                    Image(systemName: "arrow.up.right")
                        .font(.system(size: 10.5, weight: .medium))
                        .foregroundStyle(.secondary)
                        .frame(width: 20, height: 20)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .opacity(hovered ? 1 : 0)
                .allowsHitTesting(hovered)
                .help("在主窗口中定位")
            }
            .frame(width: 44, alignment: .trailing)
            .padding(.top, 1)
        }
        .padding(.leading, isSubtask ? 24 : 8)
        .padding(.trailing, 8)
        .padding(.vertical, 8)
        .overlay(alignment: .leading) {
            if isSubtask {
                Rectangle()
                    .fill(list.swiftUIColor.opacity(0.25))
                    .frame(width: 1.5)
                    .padding(.leading, 14)
                    .padding(.vertical, 6)
            }
        }
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(hovered ? Color.primary.opacity(0.055) : Color.clear)
        )
        .contentShape(Rectangle())
        .onTapGesture {
            onOpen()
        }
        .onHover { over in
            hovered = over
        }
        .opacity(isCompleting ? 0.35 : 1.0)
        .animation(.easeOut(duration: 0.2), value: isCompleting)
        .contextMenu {
            Button("标记为已完成") {
                store.toggleCompleteAnimated(id: task.id)
            }
            Button(task.isFlagged ? "取消旗标" : "添加旗标") {
                store.toggleFlag(id: task.id)
            }
            Button("推迟 1 小时") {
                store.snoozeTask(id: task.id, hours: 1)
            }
            Divider()
            Button("在主窗口中查看") {
                onOpen()
            }
            Divider()
            Button("删除提醒事项", role: .destructive) {
                store.deleteTask(id: task.id)
            }
        }
    }

    private func dueColor(for tone: DueTone) -> Color {
        switch tone {
        case .late: return NavTheme.danger
        case .soon: return NavTheme.accentBlue
        case .normal: return .secondary
        }
    }
}
