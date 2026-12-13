import AppKit
import SwiftUI

@main
struct NavigatorApp: App {
    @State private var store = NavigatorStore()

    var body: some Scene {
        WindowGroup("TODO") {
            ContentView(store: store)
                .frame(minWidth: 740, minHeight: 520)
                .preferredColorScheme(store.appearance.colorScheme)
                .onAppear {
                    store.bootstrap()
                }
        }
        .windowStyle(.hiddenTitleBar)
        .commands {
            CommandGroup(replacing: .appSettings) {
                Button("设置…") {
                    store.openSettings(tab: .general)
                }
                .keyboardShortcut(",", modifiers: .command)
            }
            CommandGroup(replacing: .newItem) {
                Button("新建提醒事项") {
                    _ = store.createInlineTask()
                }
                .keyboardShortcut("n", modifiers: .command)

                Button("新建子任务") {
                    store.createSubtaskForActiveTask()
                }
                .keyboardShortcut("n", modifiers: [.command, .shift])
                .disabled(!store.canCreateSubtaskForActiveTask)

                Button("新建列表…") {
                    store.showAddListSheet = true
                }
                .keyboardShortcut("l", modifiers: .command)

                Button("搜索") {
                    store.focusSearchTrigger += 1
                }
                .keyboardShortcut("f", modifiers: .command)

                Button("命令面板") {
                    store.showCommandPalette = true
                }
                .keyboardShortcut("k", modifiers: .command)

                Divider()

                Button("缩进提醒事项") {
                    store.indentSelectedTask()
                }
                .keyboardShortcut("]", modifiers: .command)
                .disabled(!store.canIndentSelectedTask)

                Button("减少缩进") {
                    store.outdentSelectedTask()
                }
                .keyboardShortcut("[", modifiers: .command)
                .disabled(!store.canOutdentSelectedTask)

                Button("删除提醒事项") {
                    store.deleteActiveTask()
                }
                .keyboardShortcut(.delete, modifiers: .command)
                .disabled(!store.canDeleteActiveTask)

                Divider()

                Button("粘贴图片到当前提醒") {
                    guard let id = store.activeActionTaskID ?? store.inspectorTaskID else { return }
                    let pb = NSPasteboard.general
                    if let png = pb.data(forType: .png) {
                        store.attachImage(to: id, data: png, ext: "png")
                    } else if let tiff = pb.data(forType: .tiff),
                              let rep = NSBitmapImageRep(data: tiff),
                              let png = rep.representation(using: .png, properties: [:]) {
                        store.attachImage(to: id, data: png, ext: "png")
                    }
                }
                .keyboardShortcut("v", modifiers: [.command, .shift])

                Button("导出为 Markdown（复制到剪贴板）") {
                    store.copyMarkdownExport()
                }
                .keyboardShortcut("e", modifiers: [.command, .shift])

                Divider()

                Button("全局快速录入 (⌥Space)") {
                    QuickCapturePanelController.shared.toggle(store: store)
                }
            }
            CommandGroup(replacing: .undoRedo) {
                Button("撤销") {
                    store.triggerUndo()
                }
                .keyboardShortcut("z", modifiers: .command)
                .disabled(!store.canUndo)

                Button("重做") {
                    store.triggerRedo()
                }
                .keyboardShortcut("z", modifiers: [.command, .shift])
                .disabled(!store.canRedo)
            }
            CommandMenu("视图") {
                Button("今天") { store.section = .today }
                    .keyboardShortcut("1", modifiers: .command)
                Button("计划") { store.section = .scheduled }
                    .keyboardShortcut("2", modifiers: .command)
                Button("全部") { store.section = .all }
                    .keyboardShortcut("3", modifiers: .command)
                Button("旗标") { store.section = .flagged }
                    .keyboardShortcut("4", modifiers: .command)
                Button("完成") { store.section = .completed }
                    .keyboardShortcut("5", modifiers: .command)
            }
        }

        MenuBarExtra("TODO", systemImage: "checklist") {
            MenuBarQuickCaptureView(store: store)
        }
        .menuBarExtraStyle(.window)
    }
}

private struct MenuBarQuickCaptureView: View {
    @Bindable var store: NavigatorStore
    @State private var title: String = ""
    @State private var selectedListID: String = TaskListItem.defaultID
    @State private var dueToday: Bool = true
    @FocusState private var focused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("快速记录 TODO")
                    .font(.system(size: 13, weight: .semibold))
                Spacer()
                Text("今日待办 \(store.todayCount)")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
            }

            TextField("输入标题（支持 #标签、!1-!3、今天/明天 18:00）", text: $title)
                .textFieldStyle(.roundedBorder)
                .font(.system(size: 13))
                .focused($focused)
                .onSubmit { saveQuickTask() }

            HStack(spacing: 8) {
                Picker("", selection: $selectedListID) {
                    ForEach(store.liveLists) { list in
                        Text(list.name).tag(list.id)
                    }
                }
                .labelsHidden()
                .frame(maxWidth: 120)

                Toggle("今天", isOn: $dueToday)
                    .toggleStyle(.checkbox)
                    .font(.system(size: 12))

                Spacer()

                Button("添加") { saveQuickTask() }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
                    .disabled(title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }

            Divider()

            HStack {
                Button("打开主窗口") {
                    NSApp.activate(ignoringOtherApps: true)
                    for win in NSApp.windows where win.canBecomeMain {
                        win.makeKeyAndOrderFront(nil)
                        break
                    }
                }
                .buttonStyle(.plain)
                .font(.system(size: 12))
                .foregroundStyle(NavTheme.accentBlue)
                Spacer()
            }
        }
        .padding(12)
        .frame(width: 310)
        .onAppear {
            if let first = store.liveLists.first, !store.liveLists.contains(where: { $0.id == selectedListID }) {
                selectedListID = first.id
            }
            focused = true
        }
    }

    private func saveQuickTask() {
        let clean = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { return }
        let due = dueToday ? DateHelper.presetDate(daysOffset: 0, hour: 18) : nil
        let saved = store.createInlineTask(in: selectedListID, title: clean, dueAt: due, focusInline: false)
        store.applyQuickSyntaxIfNeeded(id: saved.id)
        title = ""
    }
}

struct ContentView: View {
    @Bindable var store: NavigatorStore
    @State private var keyMonitor: Any?

    var body: some View {
        NavigationSplitView {
            SidebarView(store: store)
                .navigationSplitViewColumnWidth(min: 200, ideal: 220, max: 255)
        } detail: {
            mainDetailArea
                .background(Color(nsColor: .textBackgroundColor))
        }
        .popover(
            isPresented: Binding(
                get: { store.inspectorTaskID != nil },
                set: { if !$0 { store.closeInspector() } }
            ),
            attachmentAnchor: inspectorAnchor,
            arrowEdge: .trailing
        ) {
            if let id = store.inspectorTaskID {
                TaskInspectorPopover(taskID: id, store: store)
            }
        }
        .overlay(alignment: .bottomTrailing) {
            if let undo = store.undoBanner {
                HStack(spacing: 8) {
                    Text(undo.message)
                        .font(.system(size: 11.5))
                        .lineLimit(1)
                        .truncationMode(.tail)
                    Button("撤销") {
                        store.triggerUndo()
                    }
                    .buttonStyle(.plain)
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(NavTheme.accentBlue)
                    .fixedSize()
                    Button {
                        store.dismissUndo()
                    } label: {
                        Image(systemName: "xmark")
                            .font(.system(size: 9.5, weight: .medium))
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(.tertiary)
                    .fixedSize()
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .frame(maxWidth: 260, alignment: .leading)
                .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .strokeBorder(Color.primary.opacity(0.08), lineWidth: 0.5)
                )
                .shadow(color: .black.opacity(0.1), radius: 4, y: 2)
                .padding(.trailing, 14)
                .padding(.bottom, 12)
                .transition(.opacity.combined(with: .scale(scale: 0.96, anchor: .bottomTrailing)))
            }
        }
        .animation(.easeInOut(duration: 0.16), value: store.undoBanner)
        .sheet(isPresented: $store.showAddListSheet) {
            AddListSheet(store: store, editing: nil)
        }
        .sheet(item: $store.editingList) { list in
            AddListSheet(store: store, editing: list)
        }
        .sheet(isPresented: $store.showTagManager) {
            TagManagerView(store: store)
        }
        .sheet(isPresented: $store.showSettings) {
            SettingsView(store: store)
        }
        .sheet(isPresented: $store.showCommandPalette) {
            CommandPaletteView(store: store)
        }
        .sheet(isPresented: Binding(
            get: { !store.previewImagePaths.isEmpty },
            set: { if !$0 { store.closeImagePreview() } }
        )) {
            if !store.previewImagePaths.isEmpty {
                ImageLightboxView(
                    paths: store.previewImagePaths,
                    currentIndex: Binding(
                        get: { store.previewImageIndex },
                        set: { store.previewImageIndex = $0 }
                    )
                ) {
                    store.closeImagePreview()
                }
            }
        }
        .onAppear {
            installKeyMonitor()
        }
        .onChange(of: store.section) { _, _ in
            store.endEditing(keepSelection: false)
        }
        .onDisappear {
            if let monitor = keyMonitor {
                NSEvent.removeMonitor(monitor)
                keyMonitor = nil
            }
        }
    }

    /// Anchors the floating inspector to the screen point the `(i)` button was clicked at.
    /// Presenting it from this stable root view (instead of the lazy row) keeps the
    /// popover's anchor alive when rows are recycled, moved, or deleted.
    private var inspectorAnchor: PopoverAttachmentAnchor {
        guard let screenPoint = store.inspectorAnchorScreenPoint,
              let window = NSApp.keyWindow ?? NSApp.mainWindow,
              let content = window.contentView else {
            return .point(.topTrailing)
        }
        let inWindow = window.convertPoint(fromScreen: screenPoint)
        let inContent = content.convert(inWindow, from: nil)
        let rect = CGRect(
            x: inContent.x - 2,
            y: content.bounds.height - inContent.y - 8,
            width: 4,
            height: 16
        )
        return .rect(.rect(rect))
    }

    private func installKeyMonitor() {
        guard keyMonitor == nil else { return }
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            guard !store.showSettings,
                  !store.showCommandPalette,
                  !store.showAddListSheet,
                  !store.showTagManager,
                  store.editingList == nil,
                  store.previewImagePath == nil else {
                return event
            }
            let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)

            // Handle ⌘] (indent), ⌘[ (outdent), ⇧⌘N (new subtask), and ⌘⌫ (delete task) directly
            // in keyMonitor (<1ms latency, works both when selected and while inline editing).
            if flags == [.command, .shift] {
                let ch = event.charactersIgnoringModifiers?.lowercased()
                if ch == "n" && store.canCreateSubtaskForActiveTask {
                    store.createSubtaskForActiveTask()
                    return nil
                }
            }
            if flags == .command {
                let ch = event.charactersIgnoringModifiers
                if ch == "]" {
                    if store.canIndentSelectedTask {
                        store.indentSelectedTask()
                    }
                    return nil
                }
                if ch == "[" {
                    if store.canOutdentSelectedTask {
                        store.outdentSelectedTask()
                    }
                    return nil
                }
                if event.keyCode == 51 || event.keyCode == 117 {
                    let typingInNonTaskField = store.editingTaskID == nil && (NSApp.keyWindow?.firstResponder is NSTextView)
                    if !typingInNonTaskField && store.canDeleteActiveTask {
                        store.deleteActiveTask()
                        return nil
                    }
                }
            }

            // Remaining navigation keys only apply when not actively typing in a text field.
            guard store.editingTaskID == nil else {
                return event
            }
            if let responder = NSApp.keyWindow?.firstResponder, responder is NSTextView {
                return event
            }
            if flags == .command && event.charactersIgnoringModifiers?.lowercased() == "z" {
                if store.canUndo {
                    store.triggerUndo()
                    return nil
                }
                return event
            }
            if flags == [.command, .shift] && event.charactersIgnoringModifiers?.lowercased() == "z" {
                if store.canRedo {
                    store.triggerRedo()
                    return nil
                }
                return event
            }
            let forbiddenModifiers: NSEvent.ModifierFlags = [.command, .control, .option, .shift]
            if !flags.intersection(forbiddenModifiers).isEmpty {
                return event
            }
            switch event.keyCode {
            case 126: // Up arrow
                store.moveSelection(by: -1)
                return nil
            case 125: // Down arrow
                store.moveSelection(by: 1)
                return nil
            case 49: // Space -> toggle complete on selected task (with delay animation)
                if let id = store.selectedTaskID {
                    store.toggleCompleteAnimated(id: id)
                    return nil
                }
            case 36: // Return -> focus title of selected task
                if let id = store.selectedTaskID {
                    store.beginEditing(id, field: .title)
                    return nil
                }
            case 53: // Escape -> clear selection / multi-select
                if !store.selectedTaskIDs.isEmpty {
                    store.clearMultiSelect()
                    return nil
                }
                if store.selectedTaskID != nil {
                    store.selectTask(nil)
                    return nil
                }
            case 51, 117: // Delete / Backspace / Forward Delete -> delete selected task(s) (with Undo)
                if store.canDeleteActiveTask {
                    store.deleteActiveTask()
                    return nil
                }
            default:
                break
            }
            return event
        }
    }

    // MARK: - Main Right Pane (Apple Reminders style)

    @ViewBuilder
    private var mainDetailArea: some View {
        VStack(spacing: 0) {
            // Top header area (clicking empty header area ends inline editing)
            VStack(spacing: 0) {
                // Compact top-right Sort/Filter + "+" button bar
                HStack(spacing: 6) {
                    if store.selectedTaskIDs.count > 1 {
                        HStack(spacing: 8) {
                            Text("已选 \(store.selectedTaskIDs.count) 项")
                                .font(.system(size: 11.5, weight: .semibold))
                                .foregroundStyle(NavTheme.accentBlue)
                            Button("改到明天") {
                                store.batchSetDue(DateHelper.presetDate(daysOffset: 1, hour: 18))
                            }
                            .controlSize(.mini)
                            Menu("移动到…") {
                                ForEach(store.liveLists) { list in
                                    Button(list.name) { store.batchMoveToList(list.id) }
                                }
                            }
                            .controlSize(.mini)
                            Button("删除", role: .destructive) {
                                store.batchDelete()
                            }
                            .controlSize(.mini)
                            Button("取消") { store.clearMultiSelect() }
                                .buttonStyle(.plain)
                                .font(.system(size: 11))
                                .foregroundStyle(.secondary)
                        }
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(NavTheme.accentBlue.opacity(0.09), in: Capsule())
                    }

                    Spacer()

                    if !store.isSearching && store.section != .completed {
                        Menu {
                            Section("排序方式") {
                                ForEach(TaskSortOrder.allCases) { order in
                                    Button {
                                        store.sortOrder = order
                                    } label: {
                                        if store.sortOrder == order {
                                            Label(order.label, systemImage: "checkmark")
                                        } else {
                                            Text(order.label)
                                        }
                                    }
                                }
                            }
                            Divider()
                            Section("优先级筛选") {
                                Button {
                                    store.priorityFilter = nil
                                } label: {
                                    if store.priorityFilter == nil {
                                        Label("全部优先级", systemImage: "checkmark")
                                    } else {
                                        Text("全部优先级")
                                    }
                                }
                                ForEach([TaskPriority.high, .medium, .low]) { p in
                                    Button {
                                        store.priorityFilter = p
                                    } label: {
                                        if store.priorityFilter == p {
                                            Label("仅\(p.label)优先级 (\(p.bangPrefix))", systemImage: "checkmark")
                                        } else {
                                            Text("仅\(p.label)优先级 (\(p.bangPrefix))")
                                        }
                                    }
                                }
                            }
                        } label: {
                            Image(systemName: store.sortOrder == .manual && store.priorityFilter == nil ? "arrow.up.arrow.down" : "line.3.horizontal.decrease.circle.fill")
                                .font(.system(size: 13))
                                .foregroundStyle(store.sortOrder == .manual && store.priorityFilter == nil ? .secondary : NavTheme.accentBlue)
                                .frame(width: 24, height: 24)
                                .contentShape(Rectangle())
                        }
                        .menuStyle(.borderlessButton)
                        .fixedSize()
                        .help("排序与筛选")

                        Button {
                            _ = store.createInlineTask()
                        } label: {
                            Image(systemName: "plus")
                                .font(.system(size: 15, weight: .regular))
                                .foregroundStyle(.secondary)
                                .frame(width: 24, height: 24)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .help("新建提醒事项 (⌘N)")
                    }
                }
                .padding(.horizontal, 14)
                .padding(.top, 5)

                // Compact Colored Header Title + Count
                HStack(alignment: .firstTextBaseline) {
                    Text(store.isSearching ? "搜索「\(store.searchQuery)」" : sectionTitle)
                        .font(.system(size: 24, weight: .bold))
                        .foregroundStyle(store.isSearching ? .primary : sectionTitleColor)

                    Spacer()

                    if !store.isSearching, let rightCount = headerRightCount {
                        Text("\(rightCount)")
                            .font(.system(size: 22, weight: .regular, design: .rounded))
                            .foregroundStyle(sectionTitleColor.opacity(0.85))
                            .monospacedDigit()
                    }
                }
                .padding(.horizontal, 16)
                .padding(.bottom, 5)

                // Completed Counter Bar ("N 项完成 • 清除" | "显示 / 隐藏")
                if !store.isSearching && (store.completedCountForCurrentSection > 0 || store.section == .completed) {
                    HStack(spacing: 5) {
                        Text("\(store.completedCountForCurrentSection) 项完成")
                            .font(.system(size: 11.5))
                            .foregroundStyle(.secondary)
                            .monospacedDigit()

                        if store.completedCountForCurrentSection > 0 {
                            Text("•")
                                .foregroundStyle(.tertiary)
                            Button("清除") {
                                store.clearCompletedForCurrentSection()
                            }
                            .buttonStyle(.plain)
                            .font(.system(size: 11.5))
                            .foregroundStyle(.secondary)
                        }

                        Spacer()

                        if store.section != .completed && store.completedCountForCurrentSection > 0 {
                            Button(store.showCompletedInSection ? "隐藏" : "显示") {
                                withAnimation(.easeInOut(duration: 0.18)) {
                                    store.showCompletedInSection.toggle()
                                }
                            }
                            .buttonStyle(.plain)
                            .font(.system(size: 11.5, weight: .medium))
                            .foregroundStyle(.secondary)
                        }
                    }
                    .padding(.horizontal, 16)
                    .padding(.bottom, 6)

                    Divider()
                        .padding(.horizontal, 16)
                } else {
                    Divider()
                        .padding(.horizontal, 16)
                }
            }
            .contentShape(Rectangle())
            .onTapGesture {
                store.selectTask(nil)
            }

            // Main Scrollable Reminder Stream
            GeometryReader { geo in
                ScrollViewReader { proxy in
                    ScrollView {
                        VStack(alignment: .leading, spacing: 0) {
                            LazyVStack(alignment: .leading, spacing: 0) {
                                if store.isSearching {
                                    searchResultsStream
                                } else {
                                    switch store.section {
                                    case .all:
                                        allGroupedStream
                                    case .today:
                                        flatStream(tasks: store.todayTasks, listID: nil, accent: NavTheme.accentBlue, showListBadge: true)
                                    case .scheduled:
                                        scheduledStream
                                    case .flagged:
                                        flatStream(tasks: store.flaggedTasks, listID: nil, accent: NavTheme.flaggedOrange, showListBadge: true)
                                    case .completed:
                                        completedStream
                                    case .list(let listID):
                                        let list = store.list(for: listID)
                                        flatStream(tasks: store.activeTasks(in: listID), listID: listID, accent: list.swiftUIColor, showListBadge: false)
                                    case .allTags:
                                        flatStream(tasks: store.allTaggedActiveTasks(), listID: nil, accent: NavTheme.accentBlue, showListBadge: true)
                                    case .tag(let tagID):
                                        let tagColor = store.liveTags.first(where: { $0.id == tagID })?.hue.color ?? NavTheme.accentBlue
                                        flatStream(tasks: store.activeTasks(forTag: tagID), listID: nil, accent: tagColor, showListBadge: true)
                                    }

                                    if store.section != .completed && store.showCompletedInSection {
                                        let doneRows = store.orderedHierarchy(from: store.completedTasksNotUnderActiveParentsForCurrentSection)
                                        if !doneRows.isEmpty {
                                            Text("已完成")
                                                .font(.system(size: 13, weight: .semibold))
                                                .foregroundStyle(.secondary)
                                                .padding(.horizontal, 4)
                                                .padding(.top, 16)
                                                .padding(.bottom, 4)
                                            ForEach(doneRows) { row in
                                                TaskRowView(
                                                    task: row.task,
                                                    store: store,
                                                    accentTint: store.list(for: row.task.effectiveListID).swiftUIColor,
                                                    showListBadge: store.section != .list(row.task.effectiveListID),
                                                    isSubtask: row.isSubtask,
                                                    childCount: row.childCount
                                                )
                                                .id(row.id)
                                            }
                                        }
                                    }
                                }
                            }
                            .background(
                                Color.clear
                                    .contentShape(Rectangle())
                                    .onTapGesture {
                                        store.selectTask(nil)
                                    }
                            )

                            Color.clear
                                .frame(minHeight: 60)
                                .frame(maxWidth: .infinity, maxHeight: .infinity)
                                .contentShape(Rectangle())
                                .onTapGesture {
                                    store.selectTask(nil)
                                }
                        }
                        .frame(minHeight: max(geo.size.height - 20, 0), alignment: .top)
                        .padding(.horizontal, 12)
                        .padding(.top, 4)
                        .padding(.bottom, 16)
                    }
                    .onChange(of: store.selectedTaskID) { _, newID in
                        if let newID {
                            withAnimation(.easeInOut(duration: 0.12)) {
                                proxy.scrollTo(newID)
                            }
                        }
                    }
                }
            }
        }
    }

    // MARK: - Section Streams

    @ViewBuilder
    private var allGroupedStream: some View {
        ForEach(store.liveLists) { list in
            let rows = store.orderedHierarchy(from: store.activeTasks(in: list.id), includeCompletedChildren: store.showCompletedInSection)
            VStack(alignment: .leading, spacing: 0) {
                Text(list.name)
                    .font(.system(size: 14, weight: .bold))
                    .foregroundStyle(list.swiftUIColor)
                    .padding(.horizontal, 4)
                    .padding(.top, 10)
                    .padding(.bottom, 2)

                ForEach(rows) { row in
                    TaskRowView(
                        task: row.task,
                        store: store,
                        accentTint: list.swiftUIColor,
                        showListBadge: false,
                        isSubtask: row.isSubtask,
                        childCount: row.childCount
                    )
                    .id(row.id)
                }

                PhantomTaskRow {
                    _ = store.createInlineTask(in: list.id)
                }

                Divider()
                    .padding(.top, 2)
            }
        }
    }

    @ViewBuilder
    private var scheduledStream: some View {
        let items = store.scheduledTasks
        let grouped = Dictionary(grouping: items) { DateHelper.scheduledGroupTitle(for: $0.dueAt) }
        let orderedKeys = items.reduce(into: [String]()) { acc, item in
            let k = DateHelper.scheduledGroupTitle(for: item.dueAt)
            if !acc.contains(k) { acc.append(k) }
        }
        if orderedKeys.isEmpty {
            PhantomTaskRow {
                _ = store.createInlineTask(dueAt: DateHelper.presetDate(daysOffset: 0, hour: 18))
            }
        } else {
            ForEach(orderedKeys, id: \.self) { day in
                Text(day)
                    .font(.system(size: 14, weight: .bold))
                    .foregroundStyle(day == "已逾期" ? NavTheme.danger : .primary)
                    .padding(.horizontal, 4)
                    .padding(.top, 14)
                    .padding(.bottom, 4)

                ForEach(store.orderedHierarchy(from: grouped[day] ?? [], includeCompletedChildren: store.showCompletedInSection)) { row in
                    TaskRowView(
                        task: row.task,
                        store: store,
                        accentTint: store.list(for: row.task.effectiveListID).swiftUIColor,
                        showListBadge: true,
                        isSubtask: row.isSubtask,
                        childCount: row.childCount
                    )
                    .id(row.id)
                }
            }
            PhantomTaskRow {
                _ = store.createInlineTask(dueAt: DateHelper.presetDate(daysOffset: 0, hour: 18))
            }
        }
    }

    @ViewBuilder
    private var completedStream: some View {
        let items = store.completedTasks
        let grouped = Dictionary(grouping: items) { DateHelper.completedGroupTitle(for: $0.completedAt) }
        let orderedKeys = items.reduce(into: [String]()) { acc, item in
            let k = DateHelper.completedGroupTitle(for: item.completedAt)
            if !acc.contains(k) { acc.append(k) }
        }
        if orderedKeys.isEmpty {
            Text("暂无已完成的提醒事项")
                .font(.system(size: 13))
                .foregroundStyle(.tertiary)
                .frame(maxWidth: .infinity, alignment: .center)
                .padding(.top, 60)
        } else {
            ForEach(orderedKeys, id: \.self) { day in
                Text(day)
                    .font(.system(size: 14, weight: .bold))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 4)
                    .padding(.top, 14)
                    .padding(.bottom, 4)

                ForEach(store.orderedHierarchy(from: grouped[day] ?? [])) { row in
                    TaskRowView(
                        task: row.task,
                        store: store,
                        accentTint: store.list(for: row.task.effectiveListID).swiftUIColor,
                        showListBadge: true,
                        isSubtask: row.isSubtask,
                        childCount: row.childCount
                    )
                    .id(row.id)
                }
            }
        }
    }

    @ViewBuilder
    private func flatStream(tasks: [TaskItem], listID: String?, accent: Color, showListBadge: Bool) -> some View {
        let rows = store.orderedHierarchy(from: tasks, includeCompletedChildren: store.showCompletedInSection)
        if rows.isEmpty {
            VStack(spacing: 6) {
                Image(systemName: store.section == .today ? "checkmark.circle" : "tray")
                    .font(.system(size: 24, weight: .light))
                    .foregroundStyle(.tertiary)
                Text(emptyStateText)
                    .font(.system(size: 13))
                    .foregroundStyle(.tertiary)
            }
            .frame(maxWidth: .infinity)
            .padding(.top, 42)
            .padding(.bottom, 16)
        } else {
            ForEach(rows) { row in
                TaskRowView(
                    task: row.task,
                    store: store,
                    accentTint: listID == nil ? store.list(for: row.task.effectiveListID).swiftUIColor : accent,
                    showListBadge: showListBadge,
                    isSubtask: row.isSubtask,
                    childCount: row.childCount
                )
                .id(row.id)
            }
        }
        PhantomTaskRow {
            _ = store.createInlineTask(in: listID)
        }
    }

    private var emptyStateText: String {
        if store.priorityFilter != nil {
            return "当前筛选条件下暂无提醒事项"
        }
        switch store.section {
        case .today: return "今天的事项已全部完成"
        case .flagged: return "暂无标旗提醒事项"
        case .allTags, .tag: return "该标签下暂无提醒事项"
        default: return "暂无提醒事项，点击下方虚线圆圈快速添加"
        }
    }

    @ViewBuilder
    private var searchResultsStream: some View {
        let results = store.globalSearchResults
        if results.isEmpty {
            Text("没有找到匹配「\(store.searchQuery)」的提醒事项")
                .font(.system(size: 13))
                .foregroundStyle(.tertiary)
                .frame(maxWidth: .infinity, alignment: .center)
                .padding(.top, 60)
        } else {
            ForEach(store.orderedHierarchy(from: results)) { row in
                TaskRowView(
                    task: row.task,
                    store: store,
                    accentTint: store.list(for: row.task.effectiveListID).swiftUIColor,
                    showListBadge: true,
                    isSubtask: row.isSubtask,
                    childCount: row.childCount
                )
            }
        }
    }

    // MARK: - Section Metadata

    private var sectionTitle: String {
        switch store.section {
        case .today: return "今天"
        case .scheduled: return "计划"
        case .all: return "全部"
        case .flagged: return "旗标"
        case .completed: return "完成"
        case .list(let id): return store.list(for: id).name
        case .allTags: return "所有标签"
        case .tag(let id):
            let lbl = store.liveTags.first(where: { $0.id == id })?.label ?? "标签"
            return "#\(lbl)"
        }
    }

    private var sectionTitleColor: Color {
        switch store.section {
        case .today: return NavTheme.accentBlue
        case .scheduled: return NavTheme.scheduledRed
        case .all: return .primary
        case .flagged: return NavTheme.flaggedOrange
        case .completed: return NavTheme.completedGray
        case .list(let id): return store.list(for: id).swiftUIColor
        case .allTags: return .primary
        case .tag(let id): return store.liveTags.first(where: { $0.id == id })?.hue.color ?? NavTheme.accentBlue
        }
    }

    private var headerRightCount: Int? {
        switch store.section {
        case .all, .completed: return nil
        case .today: return store.todayCount
        case .scheduled: return store.scheduledCount
        case .flagged: return store.flaggedCount
        case .list(let id): return store.activeTasks(in: id).count
        case .allTags: return store.allTaggedActiveTasks().count
        case .tag(let id): return store.activeTasks(forTag: id).count
        }
    }
}

// MARK: - Command Palette (⌘K)

private struct PaletteEntry: Identifiable {
    let id: String
    let title: String
    let icon: String
    let shortcut: String
    let group: String
    let action: () -> Void
}

struct CommandPaletteView: View {
    @Bindable var store: NavigatorStore
    @State private var query: String = ""
    @State private var selectedIndex: Int = 0
    @State private var keyMonitor: Any?
    @FocusState private var focused: Bool

    private var entries: [PaletteEntry] {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        var list: [PaletteEntry] = [
            PaletteEntry(id: "cmd_new", title: "新建提醒事项", icon: "plus.circle", shortcut: "⌘N", group: "快捷操作") {
                store.showCommandPalette = false
                _ = store.createInlineTask()
            }
        ]
        if store.canCreateSubtaskForActiveTask {
            list.append(PaletteEntry(id: "cmd_new_subtask", title: "新建子任务", icon: "arrow.turn.down.right", shortcut: "⇧⌘N", group: "快捷操作") {
                store.showCommandPalette = false
                store.createSubtaskForActiveTask()
            })
        }
        if store.canDeleteActiveTask {
            list.append(PaletteEntry(id: "cmd_delete", title: "删除当前提醒事项", icon: "trash", shortcut: "⌘⌫", group: "快捷操作") {
                store.showCommandPalette = false
                store.deleteActiveTask()
            })
        }
        list.append(contentsOf: [
            PaletteEntry(id: "cmd_new_list", title: "添加新列表", icon: "folder.badge.plus", shortcut: "⌘L", group: "快捷操作") {
                store.showCommandPalette = false
                store.showAddListSheet = true
            },
            PaletteEntry(id: "cmd_settings", title: "打开设置（含局域网同步）", icon: "gearshape", shortcut: "⌘,", group: "快捷操作") {
                store.showCommandPalette = false
                store.openSettings(tab: .general)
            },
            PaletteEntry(id: "cmd_sync", title: "立即同步", icon: "arrow.triangle.2.circlepath", shortcut: "", group: "快捷操作") {
                store.syncNow()
                store.showCommandPalette = false
            }
        ])
        if !q.isEmpty {
            list = list.filter { $0.title.lowercased().contains(q) }
        }
        let tasks: [TaskItem] = q.isEmpty
            ? Array(store.liveTasks.filter { !$0.isDone }.prefix(6))
            : Array(store.liveTasks.filter { $0.title.lowercased().contains(q) || $0.notes.lowercased().contains(q) }.prefix(8))
        for task in tasks {
            list.append(PaletteEntry(
                id: "task_\(task.id)",
                title: task.title.isEmpty ? "未命名提醒" : task.title,
                icon: task.isDone ? "checkmark.circle.fill" : "circle",
                shortcut: store.list(for: task.effectiveListID).name,
                group: "提醒事项"
            ) {
                store.section = .list(task.effectiveListID)
                store.selectTask(task.id)
                store.showCommandPalette = false
            })
        }
        return list
    }

    var body: some View {
        let items = entries
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Image(systemName: "command")
                    .foregroundStyle(.secondary)
                TextField("跳转提醒事项、列表或执行命令…", text: $query)
                    .textFieldStyle(.plain)
                    .font(.system(size: 15))
                    .focused($focused)
                    .onSubmit {
                        if items.indices.contains(selectedIndex) {
                            items[selectedIndex].action()
                        }
                    }
                Button("Esc") { store.showCommandPalette = false }
                    .buttonStyle(.plain)
                    .font(.system(size: 11))
                    .foregroundStyle(.tertiary)
            }
            .padding(14)

            Divider()

            ScrollViewReader { proxy in
                ScrollView {
                    VStack(alignment: .leading, spacing: 2) {
                        if items.isEmpty {
                            Text("没有匹配的命令或提醒事项")
                                .font(.system(size: 13))
                                .foregroundStyle(.tertiary)
                                .frame(maxWidth: .infinity, alignment: .center)
                                .padding(.top, 40)
                        } else {
                            ForEach(Array(items.enumerated()), id: \.element.id) { idx, entry in
                                if idx == 0 || items[idx - 1].group != entry.group {
                                    Text(entry.group)
                                        .font(.system(size: 11, weight: .semibold))
                                        .foregroundStyle(.secondary)
                                        .padding(.horizontal, 10)
                                        .padding(.top, idx == 0 ? 6 : 10)
                                        .padding(.bottom, 2)
                                }
                                let isHighlighted = idx == selectedIndex
                                Button(action: entry.action) {
                                    HStack(spacing: 10) {
                                        Image(systemName: entry.icon)
                                            .font(.system(size: 13))
                                            .foregroundStyle(isHighlighted ? NavTheme.accentBlue : .secondary)
                                            .frame(width: 18)
                                        Text(entry.title)
                                            .font(.system(size: 13))
                                            .lineLimit(1)
                                        Spacer()
                                        if !entry.shortcut.isEmpty {
                                            Text(entry.shortcut)
                                                .font(.system(size: 11))
                                                .foregroundStyle(.tertiary)
                                        }
                                    }
                                    .padding(.horizontal, 10)
                                    .padding(.vertical, 7)
                                    .background(
                                        RoundedRectangle(cornerRadius: 7, style: .continuous)
                                            .fill(isHighlighted ? NavTheme.accentBlue.opacity(0.12) : Color.clear)
                                    )
                                    .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                                .id(entry.id)
                                .onHover { over in
                                    if over { selectedIndex = idx }
                                }
                            }
                        }
                    }
                    .padding(8)
                }
                .onChange(of: selectedIndex) { _, newIdx in
                    let currentItems = entries
                    if currentItems.indices.contains(newIdx) {
                        proxy.scrollTo(currentItems[newIdx].id, anchor: .center)
                    }
                }
            }
        }
        .frame(width: 480, height: 380)
        .onAppear {
            focused = true
            installPaletteKeyMonitor()
        }
        .onDisappear {
            removePaletteKeyMonitor()
        }
        .onChange(of: query) { _, _ in selectedIndex = 0 }
    }

    private func installPaletteKeyMonitor() {
        guard keyMonitor == nil else { return }
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            if let tv = NSApp.keyWindow?.firstResponder as? NSTextView, tv.hasMarkedText() {
                return event
            }
            let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
            if !flags.intersection([.command, .option, .control]).isEmpty {
                return event
            }
            let currentItems = entries
            switch event.keyCode {
            case 125: // Down arrow
                if !currentItems.isEmpty {
                    selectedIndex = (selectedIndex + 1) % currentItems.count
                }
                return nil
            case 126: // Up arrow
                if !currentItems.isEmpty {
                    selectedIndex = (selectedIndex - 1 + currentItems.count) % currentItems.count
                }
                return nil
            case 53: // Escape
                store.showCommandPalette = false
                return nil
            case 36, 76: // Return / Keypad Enter
                if currentItems.indices.contains(selectedIndex) {
                    currentItems[selectedIndex].action()
                    return nil
                }
            default:
                break
            }
            return event
        }
    }

    private func removePaletteKeyMonitor() {
        if let monitor = keyMonitor {
            NSEvent.removeMonitor(monitor)
            keyMonitor = nil
        }
    }
}

// MARK: - Zoomable Image Lightbox

struct ImageLightboxView: View {
    let paths: [String]
    @Binding var currentIndex: Int
    let onClose: () -> Void

    @State private var scale: CGFloat = 1.0
    @State private var lastScale: CGFloat = 1.0
    @State private var offset: CGSize = .zero
    @State private var lastOffset: CGSize = .zero
    @State private var copiedFeedback: Bool = false

    private var activePath: String {
        guard paths.indices.contains(currentIndex) else { return paths.first ?? "" }
        return paths[currentIndex]
    }

    private var activeImage: NSImage? {
        NSImage(contentsOfFile: activePath)
    }

    var body: some View {
        VStack(spacing: 0) {
            GeometryReader { geo in
                ZStack {
                    Color.black.opacity(0.92)
                    if let image = activeImage {
                        Image(nsImage: image)
                            .resizable()
                            .scaledToFit()
                            .scaleEffect(scale)
                            .offset(offset)
                            .frame(width: geo.size.width, height: geo.size.height)
                            .clipped()
                            .gesture(
                                MagnifyGesture()
                                    .onChanged { value in
                                        let next = min(max(lastScale * value.magnification, 1.0), 5.0)
                                        scale = next
                                        if next <= 1.01 {
                                            offset = .zero
                                            lastOffset = .zero
                                        }
                                    }
                                    .onEnded { _ in
                                        lastScale = scale
                                    }
                            )
                            .simultaneousGesture(
                                DragGesture()
                                    .onChanged { value in
                                        guard scale > 1.01 else { return }
                                        offset = CGSize(
                                            width: lastOffset.width + value.translation.width,
                                            height: lastOffset.height + value.translation.height
                                        )
                                    }
                                    .onEnded { _ in
                                        lastOffset = offset
                                    }
                            )
                            .onTapGesture(count: 2) {
                                withAnimation(.easeInOut(duration: 0.18)) {
                                    if scale > 1.2 {
                                        resetZoom()
                                    } else {
                                        scale = 2.5
                                        lastScale = 2.5
                                    }
                                }
                            }
                    }

                    if paths.count > 1 {
                        HStack {
                            Button { stepImage(-1) } label: {
                                Image(systemName: "chevron.left.circle.fill")
                                    .font(.system(size: 28))
                                    .foregroundStyle(.white.opacity(0.82))
                            }
                            .buttonStyle(.plain)
                            .padding(.leading, 14)

                            Spacer()

                            Button { stepImage(1) } label: {
                                Image(systemName: "chevron.right.circle.fill")
                                    .font(.system(size: 28))
                                    .foregroundStyle(.white.opacity(0.82))
                            }
                            .buttonStyle(.plain)
                            .padding(.trailing, 14)
                        }
                    }
                }
            }

            HStack(spacing: 10) {
                if paths.count > 1 {
                    Text("\(currentIndex + 1) / \(paths.count)")
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                    Divider().frame(height: 16)
                }

                Button {
                    zoom(by: -0.5)
                } label: {
                    Image(systemName: "minus.magnifyingglass")
                }
                .buttonStyle(.borderless)
                .disabled(scale <= 1.01)

                Button("\(Int(scale * 100))%") {
                    withAnimation(.easeInOut(duration: 0.16)) { resetZoom() }
                }
                .buttonStyle(.borderless)
                .monospacedDigit()
                .frame(minWidth: 46)

                Button {
                    zoom(by: 0.5)
                } label: {
                    Image(systemName: "plus.magnifyingglass")
                }
                .buttonStyle(.borderless)
                .disabled(scale >= 5.0)

                Divider()
                    .frame(height: 16)

                Button(copiedFeedback ? "已复制 ✓" : "复制图片") {
                    if let img = activeImage {
                        let pb = NSPasteboard.general
                        pb.clearContents()
                        pb.writeObjects([img])
                        copiedFeedback = true
                        MacHaptics.tap()
                        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
                            copiedFeedback = false
                        }
                    }
                }
                .controlSize(.small)

                Button("用预览打开") {
                    NSWorkspace.shared.open(URL(fileURLWithPath: activePath))
                }
                .controlSize(.small)

                Spacer()

                Text(paths.count > 1 ? "←/→ 切换 · 双击放大 · 缩放" : "双击放大 · 双指缩放 · 拖拽移动")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)

                Button("关闭") { onClose() }
                    .keyboardShortcut(.cancelAction)
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 9)
            .background(Color(nsColor: .textBackgroundColor))
        }
        .frame(minWidth: 680, idealWidth: 920, minHeight: 500, idealHeight: 680)
        .onKeyPress(.leftArrow) {
            stepImage(-1)
            return .handled
        }
        .onKeyPress(.rightArrow) {
            stepImage(1)
            return .handled
        }
        .onKeyPress(characters: CharacterSet(charactersIn: "+=")) { _ in
            zoom(by: 0.5)
            return .handled
        }
        .onKeyPress(characters: CharacterSet(charactersIn: "-")) { _ in
            zoom(by: -0.5)
            return .handled
        }
        .onKeyPress(characters: CharacterSet(charactersIn: "0")) { _ in
            withAnimation(.easeInOut(duration: 0.16)) { resetZoom() }
            return .handled
        }
    }

    private func stepImage(_ delta: Int) {
        guard paths.count > 1 else { return }
        currentIndex = (currentIndex + delta + paths.count) % paths.count
        resetZoom()
    }

    private func zoom(by delta: CGFloat) {
        withAnimation(.easeInOut(duration: 0.15)) {
            let next = min(max(scale + delta, 1.0), 5.0)
            scale = next
            lastScale = next
            if next <= 1.01 {
                offset = .zero
                lastOffset = .zero
            }
        }
    }

    private func resetZoom() {
        scale = 1.0
        lastScale = 1.0
        offset = .zero
        lastOffset = .zero
    }
}

// MARK: - Tag Manager Sheet

struct TagManagerView: View {
    @Bindable var store: NavigatorStore
    @State private var draftLabel: String = ""
    @State private var draftHue: TagHue = .blue

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text("管理标签")
                    .font(.system(size: 16, weight: .semibold))
                Spacer()
                Button("完成") { store.showTagManager = false }
            }

            VStack(spacing: 8) {
                ForEach(store.liveTags) { tag in
                    HStack(spacing: 8) {
                        Button {
                            var copy = tag
                            copy.hue = tag.hue.next
                            store.updateTag(copy)
                        } label: {
                            Circle().fill(tag.hue.color).frame(width: 14, height: 14)
                        }
                        .buttonStyle(.plain)
                        .help("点击切换颜色")

                        TextField("", text: Binding(
                            get: { tag.label },
                            set: { val in
                                var copy = tag
                                copy.label = val
                                store.updateTag(copy)
                            }
                        ))
                        .textFieldStyle(.roundedBorder)

                        Button(role: .destructive) {
                            store.deleteTag(id: tag.id)
                        } label: {
                            Image(systemName: "trash")
                                .foregroundStyle(.red)
                        }
                        .buttonStyle(.borderless)
                    }
                }
            }

            Divider()

            HStack(spacing: 8) {
                Button {
                    draftHue = draftHue.next
                } label: {
                    Circle().fill(draftHue.color).frame(width: 14, height: 14)
                }
                .buttonStyle(.plain)

                TextField("新标签名称", text: $draftLabel)
                    .textFieldStyle(.roundedBorder)
                    .onSubmit {
                        store.createTag(label: draftLabel, hue: draftHue)
                        draftLabel = ""
                    }

                Button("添加") {
                    store.createTag(label: draftLabel, hue: draftHue)
                    draftLabel = ""
                }
                .buttonStyle(.borderedProminent)
                .disabled(draftLabel.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
        .padding(18)
        .frame(width: 360)
    }
}
