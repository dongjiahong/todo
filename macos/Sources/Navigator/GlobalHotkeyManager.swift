import AppKit
import Carbon
import SwiftUI

/// System-wide global hotkey (`⌥Space`) using Carbon `RegisterEventHotKey`.
/// Requires zero third-party dependencies and does not trigger macOS Accessibility permission prompts.
@MainActor
final class GlobalHotkeyManager {
    static let shared = GlobalHotkeyManager()

    private var hotKeyRef: EventHotKeyRef?
    private var eventHandlerRef: EventHandlerRef?
    private var onTrigger: (() -> Void)?

    private static let hotKeySignature: OSType = 0x544F444F // 'TODO'
    private static let hotKeyID: UInt32 = 1

    func registerOptionSpace(onTrigger: @escaping () -> Void) {
        self.onTrigger = onTrigger
        guard hotKeyRef == nil else { return }

        var eventSpec = EventTypeSpec(
            eventClass: OSType(kEventClassKeyboard),
            eventKind: UInt32(kEventHotKeyPressed)
        )

        let callback: EventHandlerUPP = { _, event, _ in
            guard let event else { return OSStatus(eventNotHandledErr) }
            var hkID = EventHotKeyID()
            let status = GetEventParameter(
                event,
                EventParamName(kEventParamDirectObject),
                EventParamType(typeEventHotKeyID),
                nil,
                MemoryLayout<EventHotKeyID>.size,
                nil,
                &hkID
            )
            if status == noErr, hkID.signature == GlobalHotkeyManager.hotKeySignature, hkID.id == GlobalHotkeyManager.hotKeyID {
                Task { @MainActor in
                    GlobalHotkeyManager.shared.onTrigger?()
                }
                return noErr
            }
            return OSStatus(eventNotHandledErr)
        }

        InstallEventHandler(
            GetApplicationEventTarget(),
            callback,
            1,
            &eventSpec,
            nil,
            &eventHandlerRef
        )

        let id = EventHotKeyID(signature: Self.hotKeySignature, id: Self.hotKeyID)
        // kVK_Space (49) + optionKey
        RegisterEventHotKey(
            UInt32(kVK_Space),
            UInt32(optionKey),
            id,
            GetApplicationEventTarget(),
            0,
            &hotKeyRef
        )
    }

    func unregister() {
        if let ref = hotKeyRef {
            UnregisterEventHotKey(ref)
            hotKeyRef = nil
        }
        if let handler = eventHandlerRef {
            RemoveEventHandler(handler)
            eventHandlerRef = nil
        }
    }
}

/// Spotlight-like floating quick-capture HUD panel triggered by `⌥Space` from any app.
@MainActor
final class QuickCapturePanelController {
    static let shared = QuickCapturePanelController()

    private var panel: NSPanel?
    private weak var store: NavigatorStore?

    func toggle(store: NavigatorStore) {
        self.store = store
        if let panel, panel.isVisible {
            dismiss()
            return
        }
        show(store: store)
    }

    func dismiss() {
        panel?.orderOut(nil)
    }

    private func show(store: NavigatorStore) {
        let hosting = NSHostingController(
            rootView: FloatingQuickCaptureView(store: store) { [weak self] in
                self?.dismiss()
            }
        )

        let p: NSPanel
        if let existing = panel {
            existing.contentViewController = hosting
            p = existing
        } else {
            p = NSPanel(
                contentRect: NSRect(x: 0, y: 0, width: 500, height: 156),
                styleMask: [.nonactivatingPanel, .titled, .fullSizeContentView],
                backing: .buffered,
                defer: false
            )
            p.isFloatingPanel = true
            p.level = .floating
            p.titleVisibility = .hidden
            p.titlebarAppearsTransparent = true
            p.isMovableByWindowBackground = true
            p.backgroundColor = .clear
            p.isOpaque = false
            p.hasShadow = true
            p.hidesOnDeactivate = true
            p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
            p.contentViewController = hosting
            panel = p
        }

        if let screen = NSScreen.main ?? NSScreen.screens.first {
            let vf = screen.visibleFrame
            let w: CGFloat = 500
            let h: CGFloat = 156
            let x = vf.midX - w / 2
            let y = vf.midY + vf.height * 0.14
            p.setFrame(NSRect(x: x, y: y, width: w, height: h), display: true)
        }
        NSApp.activate(ignoringOtherApps: true)
        p.makeKeyAndOrderFront(nil)
    }
}

private struct FloatingQuickCaptureView: View {
    @Bindable var store: NavigatorStore
    let onClose: () -> Void

    @State private var title: String = ""
    @State private var selectedListID: String = TaskListItem.defaultID
    @State private var dueToday: Bool = true
    @FocusState private var focused: Bool

    private var parsedPreview: QuickParseResult {
        QuickTitleParser.parse(title, tags: store.liveTags)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Image(systemName: "plus.circle.fill")
                    .font(.system(size: 17))
                    .foregroundStyle(NavTheme.accentBlue)
                TextField("快速记录提醒事项（支持 #标签、!1-!3、今天/明天 18:00）", text: $title)
                    .textFieldStyle(.plain)
                    .font(.system(size: 16, weight: .medium))
                    .focused($focused)
                    .onSubmit { saveAndClose() }
                    .onExitCommand { onClose() }
            }

            // Live syntax parse preview badges
            if parsedPreview.priority != nil || parsedPreview.dueAt != nil || !parsedPreview.matchedTagIDs.isEmpty {
                HStack(spacing: 6) {
                    if let p = parsedPreview.priority {
                        Text("\(p.bangPrefix) \(p.label)")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(NavTheme.scheduledRed)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(NavTheme.scheduledRed.opacity(0.12), in: Capsule())
                    }
                    if let due = parsedPreview.dueAt, let badge = DateHelper.dueBadge(due, settled: false) {
                        Label(badge.text, systemImage: "calendar")
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(NavTheme.accentBlue)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(NavTheme.accentBlue.opacity(0.12), in: Capsule())
                    }
                    ForEach(parsedPreview.matchedTagIDs, id: \.self) { tid in
                        if let tag = store.tag(for: tid) {
                            Text("#\(tag.label)")
                                .font(.system(size: 11, weight: .medium))
                                .foregroundStyle(tag.hue.color)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background(tag.hue.color.opacity(0.12), in: Capsule())
                        }
                    }
                }
            }

            Divider()

            HStack(spacing: 10) {
                Picker("", selection: $selectedListID) {
                    ForEach(store.liveLists) { list in
                        Text(list.name).tag(list.id)
                    }
                }
                .labelsHidden()
                .frame(maxWidth: 130)

                Toggle("默认今天", isOn: $dueToday)
                    .toggleStyle(.checkbox)
                    .font(.system(size: 12))

                Spacer()

                Text("⌥Space 随时呼出 · ↵ 保存")
                    .font(.system(size: 11))
                    .foregroundStyle(.tertiary)

                Button("添加") { saveAndClose() }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
                    .disabled(title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
        .padding(16)
        .frame(width: 500)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.12), lineWidth: 0.75)
        )
        .onAppear {
            if let first = store.liveLists.first, !store.liveLists.contains(where: { $0.id == selectedListID }) {
                selectedListID = first.id
            }
            focused = true
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) {
                focused = true
            }
        }
    }

    private func saveAndClose() {
        let clean = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { return }
        let due = dueToday ? DateHelper.presetDate(daysOffset: 0, hour: 18) : nil
        let saved = store.createInlineTask(in: selectedListID, title: clean, dueAt: due, focusInline: false)
        store.applyQuickSyntaxIfNeeded(id: saved.id)
        MacHaptics.tap()
        title = ""
        onClose()
    }
}
