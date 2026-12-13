import Foundation
import CNavigatorCore

private final class CallbackRegistry {
    static let shared = CallbackRegistry()
    var handler: ((String) -> Void)?
}

private let cSyncCallback: nav_event_cb = { rawPtr in
    guard let rawPtr else { return }
    let json = String(cString: rawPtr)
    DispatchQueue.main.async {
        CallbackRegistry.shared.handler?(json)
    }
}

/// Thin Swift facade over the compiled Go Core C-ABI (`libnavigator_core.a`).
final class CoreBridge {
    static let shared = CoreBridge()

    // Create fresh encoder/decoder per call so concurrent queues (main, coreWriteQueue,
    // sync callbacks) never race on shared Foundation coder instances.
    private var decoder: JSONDecoder { JSONDecoder() }
    private var encoder: JSONEncoder { JSONEncoder() }

    private func takeString(_ ptr: UnsafeMutablePointer<CChar>?) -> String {
        guard let ptr else { return "" }
        defer { NavFreeString(ptr) }
        return String(cString: ptr)
    }

    func open(dataDir: String, onEvent: @escaping (SyncEvent) -> Void) {
        CallbackRegistry.shared.handler = { [weak self] json in
            guard let self, let data = json.data(using: .utf8),
                  let ev = try? self.decoder.decode(SyncEvent.self, from: data) else { return }
            onEvent(ev)
        }
        NavSetEventCallback(cSyncCallback)
        _ = dataDir.withCString { takeString(NavOpen($0)) }
    }

    func loadBoard() -> BoardState {
        let raw = takeString(NavLoadJSON())
        guard let data = raw.data(using: .utf8) else {
            return BoardState(tasks: [], tags: [], lists: [], seeded: false)
        }
        do {
            return try decoder.decode(BoardState.self, from: data)
        } catch {
            NSLog("[CoreBridge] loadBoard decode failed: \(error)")
            return BoardState(tasks: [], tags: [], lists: [], seeded: false)
        }
    }

    @discardableResult
    func saveTask(_ task: TaskItem) -> TaskItem {
        guard let data = try? encoder.encode(task),
              let json = String(data: data, encoding: .utf8) else { return task }
        let out = json.withCString { takeString(NavSaveTaskJSON($0)) }
        if let outData = out.data(using: .utf8),
           let saved = try? decoder.decode(TaskItem.self, from: outData) {
            return saved
        }
        return task
    }

    func completeTask(id: String, done: Bool) -> [TaskItem] {
        let out = id.withCString { takeString(NavCompleteTask($0, done ? 1 : 0)) }
        if let data = out.data(using: .utf8),
           let list = try? decoder.decode([TaskItem].self, from: data) {
            return list
        }
        return []
    }

    func deleteTask(id: String, deleted: Bool) {
        _ = id.withCString { takeString(NavDeleteTask($0, deleted ? 1 : 0)) }
    }

    @discardableResult
    func clearCompleted(listID: String?) -> [TaskItem] {
        let target = listID ?? ""
        let out = target.withCString { takeString(NavClearCompleted($0)) }
        if let data = out.data(using: .utf8),
           let list = try? decoder.decode([TaskItem].self, from: data) {
            return list
        }
        return []
    }

    @discardableResult
    func saveList(_ list: TaskListItem) -> TaskListItem {
        guard let data = try? encoder.encode(list),
              let json = String(data: data, encoding: .utf8) else { return list }
        let out = json.withCString { takeString(NavSaveListJSON($0)) }
        if let outData = out.data(using: .utf8),
           let saved = try? decoder.decode(TaskListItem.self, from: outData) {
            return saved
        }
        return list
    }

    func deleteList(id: String) {
        _ = id.withCString { takeString(NavDeleteList($0)) }
    }

    @discardableResult
    func saveTag(_ tag: TagItem) -> TagItem {
        guard let data = try? encoder.encode(tag),
              let json = String(data: data, encoding: .utf8) else { return tag }
        let out = json.withCString { takeString(NavSaveTagJSON($0)) }
        if let outData = out.data(using: .utf8),
           let saved = try? decoder.decode(TagItem.self, from: outData) {
            return saved
        }
        return tag
    }

    func deleteTag(id: String) {
        _ = id.withCString { takeString(NavDeleteTag($0)) }
    }

    func saveAsset(data: Data, ext: String) -> String {
        data.withUnsafeBytes { rawBuf in
            guard let base = rawBuf.baseAddress else { return "" }
            return ext.withCString { extPtr in
                takeString(NavSaveAsset(base, Int32(data.count), extPtr))
            }
        }
    }

    func assetPath(name: String) -> String {
        name.withCString { takeString(NavAssetPath($0)) }
    }

    func startSync(serve: Bool = true, port: Int = 8787) -> SyncStatus {
        let raw = takeString(NavStartSync(serve ? 1 : 0, Int32(port)))
        if let data = raw.data(using: .utf8),
           let status = try? decoder.decode(SyncStatus.self, from: data) {
            return status
        }
        return SyncStatus()
    }

    func generatePairingCode() -> String {
        takeString(NavGeneratePairingCode())
    }

    func pairWithPeer(ip: String, port: Int, code: String) -> (peer: PairedPeer?, error: String?) {
        let raw = ip.withCString { ipPtr in
            code.withCString { codePtr in
                takeString(NavPairWithPeer(ipPtr, Int32(port), codePtr))
            }
        }
        guard let data = raw.data(using: .utf8) else { return (nil, "配对失败") }
        if let errObj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
           let errMsg = errObj["error"] as? String {
            return (nil, errMsg)
        }
        let peer = try? decoder.decode(PairedPeer.self, from: data)
        return (peer, peer == nil ? "解析配对结果失败" : nil)
    }

    func deletePairedPeer(deviceID: String) {
        _ = deviceID.withCString { takeString(NavDeletePairedPeer($0)) }
    }

    func syncWithPeer(deviceID: String) -> String? {
        let raw = deviceID.withCString { takeString(NavSyncWithPeer($0)) }
        if let data = raw.data(using: .utf8),
           let errObj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
           let errMsg = errObj["error"] as? String {
            return errMsg
        }
        return nil
    }

    func syncNow() {
        NavSyncNow()
    }

    func syncStatus() -> SyncStatus {
        let raw = takeString(NavSyncStatusJSON())
        if let data = raw.data(using: .utf8),
           let status = try? decoder.decode(SyncStatus.self, from: data) {
            return status
        }
        return SyncStatus()
    }

    func getCloudSyncConfig() -> CloudSyncConfig {
        let raw = takeString(NavGetCloudSyncConfigJSON())
        if let data = raw.data(using: .utf8),
           let cfg = try? decoder.decode(CloudSyncConfig.self, from: data) {
            return cfg
        }
        return CloudSyncConfig()
    }

    func saveCloudSyncConfig(_ config: CloudSyncConfig) -> (config: CloudSyncConfig?, error: String?) {
        guard let data = try? encoder.encode(config),
              let json = String(data: data, encoding: .utf8) else {
            return (nil, "序列化配置失败")
        }
        let raw = json.withCString { takeString(NavSaveCloudSyncConfigJSON($0)) }
        guard let outData = raw.data(using: .utf8) else { return (nil, "保存配置失败") }
        if let errObj = try? JSONSerialization.jsonObject(with: outData) as? [String: Any],
           let errMsg = errObj["error"] as? String {
            return (nil, errMsg)
        }
        let saved = try? decoder.decode(CloudSyncConfig.self, from: outData)
        return (saved, saved == nil ? "解析配置失败" : nil)
    }

    func testCloudSync(_ config: CloudSyncConfig) -> String? {
        guard let data = try? encoder.encode(config),
              let json = String(data: data, encoding: .utf8) else {
            return "序列化配置失败"
        }
        let raw = json.withCString { takeString(NavTestCloudSyncJSON($0)) }
        if let outData = raw.data(using: .utf8),
           let errObj = try? JSONSerialization.jsonObject(with: outData) as? [String: Any],
           let errMsg = errObj["error"] as? String {
            return errMsg
        }
        return nil
    }

    func syncCloudNow() -> String? {
        let raw = takeString(NavSyncCloudNow())
        if let outData = raw.data(using: .utf8),
           let errObj = try? JSONSerialization.jsonObject(with: outData) as? [String: Any],
           let errMsg = errObj["error"] as? String {
            return errMsg
        }
        return nil
    }

    func flushBeforeSleep() {
        _ = takeString(NavFlushBeforeSleep())
    }

    func exportMarkdown() -> String {
        takeString(NavExportMarkdown())
    }

    func importJSON(_ raw: String) {
        _ = raw.withCString { takeString(NavImportJSON($0)) }
    }
}
