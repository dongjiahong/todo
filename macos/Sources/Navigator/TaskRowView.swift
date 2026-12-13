import AppKit
import SwiftUI
import UniformTypeIdentifiers

struct TaskRowView: View {
    let task: TaskItem
    @Bindable var store: NavigatorStore
    var accentTint: Color = NavTheme.accentBlue
    var showListBadge: Bool = false
    var isSubtask: Bool = false
    var childCount: Int = 0

    @State private var hovered = false
    @State private var isDropTargeted = false
    @State private var showDuePopover = false
    @State private var showTagPopover = false
    @State private var showImagePopover = false
    @State private var draftTitle: String = ""
    @State private var draftNotes: String = ""
    @FocusState private var focusedField: TaskFocusField?

    private var isSelected: Bool {
        store.selectedTaskID == task.id || store.selectedTaskIDs.contains(task.id)
    }

    private var isCompleting: Bool {
        store.completingTaskIDs.contains(task.id)
    }

    private var isEditing: Bool {
        store.editingTaskID == task.id
    }

    private var isInspectorOpen: Bool {
        store.inspectorTaskID == task.id
    }

    private var isCollapsed: Bool {
        store.isCollapsed(parentID: task.id)
    }

    private var taskTags: [TagItem] {
        task.tagIds.compactMap { store.tag(for: $0) }
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(alignment: .top, spacing: 8) {
                TaskCheckbox(
                    checked: task.isDone || isCompleting,
                    tint: accentTint,
                    size: 15.5,
                    onToggle: { store.toggleCompleteAnimated(id: task.id) }
                )
                .padding(.top, 1)

                VStack(alignment: .leading, spacing: 2) {
                    if isEditing {
                        inlineEditorContent
                    } else {
                        readOnlyContent
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)

                // Right-side indicators: Flag + (i) Inspector button + Subtask Chevron
                HStack(spacing: 6) {
                    if task.isFlagged && !isEditing {
                        Image(systemName: "flag.fill")
                            .font(.system(size: 11))
                            .foregroundStyle(NavTheme.flaggedOrange)
                    }

                    if !isSubtask && !task.isDone && (isSelected || isEditing || hovered) {
                        Button {
                            _ = store.createSubtask(for: task.id)
                        } label: {
                            Image(systemName: "plus.circle")
                                .font(.system(size: 13.5))
                                .foregroundStyle(.secondary)
                        }
                        .buttonStyle(.plain)
                        .help("添加子任务 (⇧⌘N)")
                    }

                    if isSelected || isEditing || hovered || isInspectorOpen {
                        Button {
                            store.openInspector(id: task.id)
                        } label: {
                            Image(systemName: "info.circle")
                                .font(.system(size: 13.5))
                                .foregroundStyle(isSelected || isEditing || isInspectorOpen ? accentTint : .secondary)
                        }
                        .buttonStyle(.plain)
                        .help("检查器详情")
                    }

                    if childCount > 0 {
                        Button {
                            withAnimation(.easeInOut(duration: 0.16)) {
                                store.toggleCollapse(parentID: task.id)
                            }
                        } label: {
                            HStack(spacing: 3) {
                                if isCollapsed {
                                    Text("\(childCount)")
                                        .font(.system(size: 11.5, weight: .medium))
                                        .foregroundStyle(.secondary)
                                        .monospacedDigit()
                                }
                                Image(systemName: isCollapsed ? "chevron.right" : "chevron.down")
                                    .font(.system(size: 11, weight: .semibold))
                                    .foregroundStyle(accentTint)
                                    .frame(width: 14, height: 14)
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .help(isCollapsed ? "展开 \(childCount) 项子任务" : "折叠子任务")
                    }
                }
                .padding(.top, 1.5)
            }
            .padding(.leading, isSubtask ? 28 : 0)
            .padding(.vertical, 5)
            .padding(.horizontal, 6)
            .overlay(alignment: .leading) {
                if isSubtask {
                    Rectangle()
                        .fill(accentTint.opacity(0.22))
                        .frame(width: 1.5)
                        .padding(.leading, 14)
                        .padding(.vertical, 4)
                }
            }
            .background(
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(
                        isSelected || isEditing
                            ? Color.primary.opacity(0.085)
                            : (hovered ? Color.primary.opacity(0.035) : Color.clear)
                    )
            )
            .contentShape(Rectangle())
            .onTapGesture {
                if NSEvent.modifierFlags.contains(.command) {
                    store.toggleMultiSelect(task.id)
                } else {
                    store.clearMultiSelect()
                    store.selectTask(task.id)
                }
            }
            .scaleEffect(isCompleting ? 0.985 : 1.0, anchor: .leading)
            .opacity(isCompleting ? 0.35 : 1.0)
            .animation(.spring(response: 0.24, dampingFraction: 0.82), value: isCompleting)

            Divider()
                .padding(.leading, isSubtask ? 58 : 30)
        }
        .overlay(alignment: .top) {
            if isDropTargeted {
                Rectangle()
                    .fill(NavTheme.accentBlue)
                    .frame(height: 2)
                    .padding(.horizontal, 6)
                    .allowsHitTesting(false)
            }
        }
        .draggable(task.id) {
            HStack(spacing: 6) {
                Circle()
                    .strokeBorder(accentTint, lineWidth: 1.5)
                    .frame(width: 11, height: 11)
                Text(task.title.isEmpty ? "新建提醒事项" : task.title)
                    .font(.system(size: 12.5, weight: .medium))
                    .lineLimit(1)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .strokeBorder(accentTint.opacity(0.4), lineWidth: 1)
            )
        }
        .dropDestination(for: String.self) { droppedIDs, _ in
            guard let first = droppedIDs.first, first != task.id else { return false }
            store.reorderTask(draggedID: first, beforeTargetID: task.id)
            return true
        } isTargeted: { targeted in
            isDropTargeted = targeted
        }
        .onHover { hovered = $0 }
        .onAppear {
            draftTitle = task.title
            draftNotes = task.notes
            applyFocusIfNeeded()
        }
        .onChange(of: isEditing) { _, nowEditing in
            if nowEditing {
                draftTitle = task.title
                draftNotes = task.notes
                applyFocusIfNeeded()
            } else {
                focusedField = nil
            }
        }
        .onChange(of: store.focusRequest) { _, _ in
            applyFocusIfNeeded()
        }
        .onChange(of: focusedField) { oldVal, newVal in
            if oldVal != nil && newVal == nil && isEditing && !showDuePopover && !showTagPopover && !showImagePopover && !isInspectorOpen {
                DispatchQueue.main.async {
                    if focusedField == nil
                        && store.editingTaskID == task.id
                        && !showDuePopover
                        && !showTagPopover
                        && !showImagePopover
                        && !isInspectorOpen {
                        store.endEditing(keepSelection: true)
                    }
                }
            }
        }
        .onChange(of: task.title) { _, newVal in
            if !isEditing { draftTitle = newVal }
        }
        .onChange(of: task.notes) { _, newVal in
            if !isEditing { draftNotes = newVal }
        }
        .contextMenu {
            Button(task.isDone ? "标记为未完成" : "标记为已完成") {
                store.toggleComplete(id: task.id)
            }
            Button(task.isFlagged ? "取消旗标" : "添加旗标") {
                store.toggleFlag(id: task.id)
            }
            if !isSubtask && !task.isDone {
                Button("添加子任务 (⇧⌘N)") {
                    _ = store.createSubtask(for: task.id)
                }
            }
            if store.canIndentTask(id: task.id) {
                Button("缩进提醒事项") {
                    store.indentTask(id: task.id)
                }
            }
            if store.canOutdentTask(id: task.id) {
                Button("减少缩进") {
                    store.outdentTask(id: task.id)
                }
            }
            Divider()
            Button("粘贴剪贴板图片") {
                pasteImageFromClipboard()
            }
            Button("添加图片文件…") {
                pickImageFromDisk()
            }
            Button("检查器详情…") {
                store.openInspector(id: task.id)
            }
            Menu("移动到列表") {
                ForEach(store.liveLists) { list in
                    Button(list.name) {
                        store.moveTaskToList(id: task.id, listID: list.id)
                    }
                }
            }
            Menu("优先级") {
                ForEach(TaskPriority.allCases) { p in
                    Button(p.label) {
                        store.setPriority(id: task.id, priority: p)
                    }
                }
            }
            Divider()
            Button("删除提醒事项", role: .destructive) {
                store.deleteTask(id: task.id)
            }
        }
    }

    private func applyFocusIfNeeded() {
        guard isEditing, let req = store.focusRequest, req.taskID == task.id else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.04) {
            if store.editingTaskID == task.id {
                focusedField = req.field
            }
        }
    }

    // MARK: - Read-only compact row (clicking row selects whole row; clicking title/notes focuses that exact field)

    @ViewBuilder
    private var readOnlyContent: some View {
        HStack(spacing: 4) {
            if task.taskPriority != .none {
                Text(task.taskPriority.bangPrefix)
                    .font(.system(size: 13.5, weight: .bold))
                    .foregroundStyle(accentTint)
            }
            Text(task.title.isEmpty ? "新建提醒事项" : task.title)
                .font(.system(size: 13.5))
                .foregroundStyle((task.isDone || isCompleting) ? .secondary : .primary)
                .strikethrough(task.isDone || isCompleting, color: .secondary.opacity(0.6))
        }
        .contentShape(Rectangle())
        .onTapGesture {
            draftTitle = task.title
            draftNotes = task.notes
            store.beginEditing(task.id, field: .title)
        }

        if !task.notes.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            notesWithClickableLinks(TaskLimits.previewNotes(task.notes))
        }

        // Inline image thumbnails right inside the notes area — 1 click to preview!
        if !task.attachmentList.isEmpty {
            inlineThumbnailsStrip(editable: false)
                .padding(.top, 4)
        }

        if !task.cleanURL.isEmpty, let url = normalizedURL(task.cleanURL) {
            Link(destination: url) {
                HStack(spacing: 4) {
                    Image(systemName: "safari")
                        .font(.system(size: 10.5))
                    Text(task.cleanURL)
                        .font(.system(size: 12))
                        .underline()
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
                .foregroundStyle(NavTheme.accentBlue)
            }
            .buttonStyle(.plain)
        }

        let badge = DateHelper.dueBadge(task.dueAt, settled: task.isDone)
        let progress = isSubtask ? (done: 0, total: 0) : store.subtaskProgress(of: task.id)
        let hasMeta = badge != nil
            || !taskTags.isEmpty
            || progress.total > 0
            || showListBadge

        if hasMeta {
            FlowLayout(spacing: 6) {
                if let badge {
                    DueBadgeView(text: badge.text, tone: badge.tone, repeating: task.activeRepeat != .none)
                }

                if showListBadge {
                    let list = store.list(for: task.effectiveListID)
                    HStack(spacing: 4) {
                        Circle().fill(list.swiftUIColor).frame(width: 6, height: 6)
                        Text(list.name)
                            .font(.system(size: 11.5))
                            .foregroundStyle(.secondary)
                    }
                }

                ForEach(taskTags) { tag in
                    Text("#\(tag.label)")
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(tag.hue.color)
                }

                if progress.total > 0 {
                    HStack(spacing: 4) {
                        MiniProgressRing(done: progress.done, total: progress.total)
                        Text("\(progress.done)/\(progress.total)")
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(.secondary)
                            .monospacedDigit()
                    }
                }
            }
            .padding(.top, 2)
        }
    }

    // MARK: - Inline Expanded Editor (multi-line notes + inline images + quick chips)

    @ViewBuilder
    private var inlineEditorContent: some View {
        HStack(spacing: 4) {
            if task.taskPriority != .none {
                Text(task.taskPriority.bangPrefix)
                    .font(.system(size: 13.5, weight: .bold))
                    .foregroundStyle(accentTint)
            }
            TextField("新提醒事项", text: $draftTitle)
                .font(.system(size: 13.5))
                .textFieldStyle(.plain)
                .focused($focusedField, equals: .title)
                .onChange(of: draftTitle) { _, val in
                    store.debouncedPatchTask(id: task.id) { t, now in
                        t.title = val
                        t.stamps?["title"] = now
                    }
                }
                .onSubmit {
                    if draftTitle.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        store.commitInlineEditIfEmpty(id: task.id)
                    } else {
                        store.flushPendingSave(id: task.id)
                        store.applyQuickSyntaxIfNeeded(id: task.id)
                        _ = store.createInlineTask(in: task.effectiveListID, parentID: task.effectiveParentID)
                    }
                }
                .onKeyPress(.tab) {
                    focusedField = .notes
                    return .handled
                }
                .onExitCommand {
                    store.applyQuickSyntaxIfNeeded(id: task.id)
                    store.endEditing(keepSelection: true)
                }
        }

        // Live #tag autocomplete + quick-syntax preview while typing
        if let tagQuery = QuickTitleParser.activeTagQuery(in: draftTitle) {
            let matches = store.liveTags.filter { tag in
                tagQuery.isEmpty || tag.label.lowercased().contains(tagQuery.lowercased())
            }
            if !matches.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 5) {
                        ForEach(matches.prefix(6)) { tag in
                            Button {
                                draftTitle = QuickTitleParser.replacingActiveTagQuery(in: draftTitle, with: tag.label)
                                MacHaptics.tap()
                            } label: {
                                Text("#\(tag.label)")
                                    .font(.system(size: 11, weight: .medium))
                                    .foregroundStyle(tag.hue.color)
                                    .padding(.horizontal, 7)
                                    .padding(.vertical, 2.5)
                                    .background(tag.hue.color.opacity(0.14), in: Capsule())
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
                .padding(.top, 2)
            }
        } else {
            let parsed = QuickTitleParser.parse(draftTitle, tags: store.liveTags)
            if parsed.priority != nil || parsed.dueAt != nil || !parsed.matchedTagIDs.isEmpty {
                HStack(spacing: 5) {
                    if let p = parsed.priority {
                        Text("\(p.bangPrefix) \(p.label)优先")
                            .font(.system(size: 10.5, weight: .semibold))
                            .foregroundStyle(NavTheme.scheduledRed)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(NavTheme.scheduledRed.opacity(0.11), in: Capsule())
                    }
                    if let due = parsed.dueAt, let badge = DateHelper.dueBadge(due, settled: false) {
                        Label(badge.text, systemImage: "calendar")
                            .font(.system(size: 10.5, weight: .medium))
                            .foregroundStyle(NavTheme.accentBlue)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(NavTheme.accentBlue.opacity(0.11), in: Capsule())
                    }
                    ForEach(parsed.matchedTagIDs, id: \.self) { tid in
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
                .padding(.top, 2)
            }
        }

        // Multi-line Notes field (supports Shift+Return / Enter wrapping, 2...10 lines)
        TextField("备注（支持多行，点击下方图像可贴图）", text: $draftNotes, axis: .vertical)
            .font(.system(size: 12.5))
            .foregroundStyle(.secondary)
            .textFieldStyle(.plain)
            .lineLimit(2...10)
            .focused($focusedField, equals: .notes)
            .onChange(of: draftNotes) { _, val in
                let capped = TaskLimits.clampedNotes(val)
                if capped != val {
                    draftNotes = capped
                    return
                }
                store.debouncedPatchTask(id: task.id) { t, now in
                    t.notes = capped
                    t.stamps?["notes"] = now
                }
            }
            .onExitCommand {
                store.endEditing(keepSelection: true)
            }

        // Inline image thumbnails right under notes during editing (with delete & quick preview)
        if !task.attachmentList.isEmpty {
            inlineThumbnailsStrip(editable: true)
                .padding(.top, 4)
        }

        // Inline tags row ("添加标签" or existing #tags)
        if taskTags.isEmpty {
            Button {
                showTagPopover.toggle()
            } label: {
                Text("添加标签")
                    .font(.system(size: 12))
                    .foregroundStyle(.tertiary)
            }
            .buttonStyle(.plain)
        } else {
            FlowLayout(spacing: 5) {
                ForEach(taskTags) { tag in
                    TagPillView(tag: tag, selected: true, interactive: true) {
                        toggleTag(tag.id)
                    }
                }
            }
            .padding(.top, 2)
        }

        // Quick Action Chips Row ([添加日期] [#] [旗标] [图像])
        HStack(spacing: 6) {
            Button {
                showDuePopover.toggle()
            } label: {
                let badge = DateHelper.dueBadge(task.dueAt, settled: task.isDone)
                HStack(spacing: 4) {
                    Image(systemName: "calendar")
                        .font(.system(size: 10.5))
                    Text(badge?.text ?? "添加日期")
                        .font(.system(size: 11.5))
                        .monospacedDigit()
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 3.5)
                .background(
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill(badge != nil ? NavTheme.accentBlue.opacity(0.12) : Color.primary.opacity(0.055))
                )
                .foregroundStyle(badge?.tone == .late ? NavTheme.danger : (badge != nil ? NavTheme.accentBlue : .secondary))
            }
            .buttonStyle(.plain)
            .popover(isPresented: $showDuePopover, arrowEdge: .bottom) {
                DueDatePopover(
                    currentDue: task.dueAt,
                    currentRepeat: task.activeRepeat,
                    onApply: { newDue, newRepeat in
                        store.patchTask(id: task.id) { t, now in
                            t.dueAt = newDue
                            t.repeatRule = newDue == nil ? RepeatRule.none : newRepeat
                            t.stamps?["dueAt"] = now
                            t.stamps?["repeatRule"] = now
                        }
                    },
                    onDismiss: { showDuePopover = false }
                )
                .background(Color(nsColor: .textBackgroundColor))
                .presentationBackground(Color(nsColor: .textBackgroundColor))
            }

            Button {
                showTagPopover.toggle()
            } label: {
                Text("#")
                    .font(.system(size: 12, weight: .medium))
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3.5)
                    .background(
                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                            .fill(Color.primary.opacity(0.055))
                    )
                    .foregroundStyle(.secondary)
            }
            .buttonStyle(.plain)
            .popover(isPresented: $showTagPopover, arrowEdge: .bottom) {
                inlineTagPopover
                    .background(Color(nsColor: .textBackgroundColor))
                    .presentationBackground(Color(nsColor: .textBackgroundColor))
            }

            Button {
                store.toggleFlag(id: task.id)
            } label: {
                Image(systemName: task.isFlagged ? "flag.fill" : "flag")
                    .font(.system(size: 11))
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(
                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                            .fill(task.isFlagged ? NavTheme.flaggedOrange.opacity(0.16) : Color.primary.opacity(0.055))
                    )
                    .foregroundStyle(task.isFlagged ? NavTheme.flaggedOrange : .secondary)
            }
            .buttonStyle(.plain)
            .help(task.isFlagged ? "取消旗标" : "添加旗标")

            Button {
                showImagePopover.toggle()
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: "photo")
                        .font(.system(size: 10.5))
                    Text(task.attachmentList.isEmpty ? "图像" : "图像 \(task.attachmentList.count)")
                        .font(.system(size: 11.5))
                        .monospacedDigit()
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 3.5)
                .background(
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill(task.attachmentList.isEmpty ? Color.primary.opacity(0.055) : NavTheme.accentBlue.opacity(0.12))
                )
                .foregroundStyle(task.attachmentList.isEmpty ? .secondary : NavTheme.accentBlue)
            }
            .buttonStyle(.plain)
            .help("粘贴或选择图片（也可按 ⇧⌘V 快速贴图）")
            .popover(isPresented: $showImagePopover, arrowEdge: .bottom) {
                VStack(alignment: .leading, spacing: 6) {
                    Button {
                        showImagePopover = false
                        pasteImageFromClipboard()
                    } label: {
                        Label("粘贴剪贴板图片 (⇧⌘V)", systemImage: "doc.on.clipboard")
                            .font(.system(size: 12.5))
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.vertical, 4)
                    }
                    .buttonStyle(.plain)

                    Divider()

                    Button {
                        showImagePopover = false
                        pickImageFromDisk()
                    } label: {
                        Label("从本地选择图片…", systemImage: "photo.on.rectangle")
                            .font(.system(size: 12.5))
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.vertical, 4)
                    }
                    .buttonStyle(.plain)
                }
                .padding(10)
                .frame(width: 195)
                .background(Color(nsColor: .textBackgroundColor))
                .presentationBackground(Color(nsColor: .textBackgroundColor))
            }
        }
        .padding(.top, 4)
    }

    @ViewBuilder
    private func inlineThumbnailsStrip(editable: Bool) -> some View {
        let resolvedPairs: [(name: String, path: String)] = task.attachmentList.compactMap { name in
            guard let url = store.assetURL(for: name) else { return nil }
            return (name, url.path)
        }
        let allPaths = resolvedPairs.map(\.path)
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                ForEach(Array(resolvedPairs.enumerated()), id: \.element.name) { idx, pair in
                    ZStack(alignment: .topTrailing) {
                        CachedThumbnailView(path: pair.path, size: 44, cornerRadius: 6)
                            .onTapGesture {
                                store.openImagePreview(paths: allPaths, initialIndex: idx)
                            }

                        if editable {
                            Button {
                                store.removeAttachment(from: task.id, name: pair.name)
                            } label: {
                                Image(systemName: "xmark.circle.fill")
                                    .font(.system(size: 12))
                                    .foregroundStyle(.white, .black.opacity(0.65))
                            }
                            .buttonStyle(.plain)
                            .offset(x: 3, y: -3)
                        }
                    }
                    .padding(.top, editable ? 3 : 0)
                    .padding(.trailing, editable ? 3 : 0)
                }
            }
        }
    }

    private var inlineTagPopover: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("选择标签")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(.secondary)
            if store.liveTags.isEmpty {
                Text("暂无标签")
                    .font(.system(size: 12))
                    .foregroundStyle(.tertiary)
            } else {
                FlowLayout(spacing: 6) {
                    ForEach(store.liveTags) { tag in
                        let on = task.tagIds.contains(tag.id)
                        TagPillView(tag: tag, selected: on, interactive: true) {
                            toggleTag(tag.id)
                        }
                    }
                }
            }
            Divider()
            Button("管理标签…") {
                showTagPopover = false
                store.showTagManager = true
            }
            .buttonStyle(.plain)
            .font(.system(size: 12))
            .foregroundStyle(NavTheme.accentBlue)
        }
        .padding(12)
        .frame(width: 240)
    }

    private func toggleTag(_ tagID: String) {
        store.patchTask(id: task.id, rescheduleNotifications: false) { t, now in
            if t.tagIds.contains(tagID) {
                t.tagIds.removeAll { $0 == tagID }
            } else {
                t.tagIds.append(tagID)
            }
            t.stamps?["tagIds"] = now
        }
    }

    private func pickImageFromDisk() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.image]
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        if panel.runModal() == .OK, let url = panel.url, let data = try? Data(contentsOf: url) {
            let ext = url.pathExtension.isEmpty ? "png" : url.pathExtension.lowercased()
            store.attachImage(to: task.id, data: data, ext: ext)
        }
    }

    private func pasteImageFromClipboard() {
        let pb = NSPasteboard.general
        if let png = pb.data(forType: .png) {
            store.attachImage(to: task.id, data: png, ext: "png")
            return
        }
        if let tiff = pb.data(forType: .tiff),
           let rep = NSBitmapImageRep(data: tiff),
           let png = rep.representation(using: .png, properties: [:]) {
            store.attachImage(to: task.id, data: png, ext: "png")
            return
        }
        if let urls = pb.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL],
           let first = urls.first,
           let data = try? Data(contentsOf: first) {
            let ext = first.pathExtension.isEmpty ? "png" : first.pathExtension.lowercased()
            store.attachImage(to: task.id, data: data, ext: ext)
        }
    }

    @ViewBuilder
    private func notesWithClickableLinks(_ text: String) -> some View {
        Text(DateHelper.attributedNotes(text))
            .font(.system(size: 12.5))
            .lineLimit(4)
            .contentShape(Rectangle())
            .onTapGesture {
                draftTitle = task.title
                draftNotes = task.notes
                store.beginEditing(task.id, field: .notes)
            }
    }

    private func normalizedURL(_ raw: String) -> URL? {
        if let url = URL(string: raw), url.scheme != nil { return url }
        return URL(string: "https://\(raw)")
    }
}

/// Dotted empty circle row at the bottom of every list/section (click to spawn inline reminder).
struct PhantomTaskRow: View {
    let onTap: () -> Void

    var body: some View {
        Button(action: onTap) {
            HStack(spacing: 8) {
                Image(systemName: "circle.dashed")
                    .font(.system(size: 15.5, weight: .light))
                    .foregroundStyle(.tertiary)
                    .frame(width: 19, height: 19)
                Spacer()
            }
            .padding(.vertical, 5)
            .padding(.horizontal, 6)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}
