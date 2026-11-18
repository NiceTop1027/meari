import AppKit
import Carbon.HIToolbox
import OSLog

/// 전역 단축키 (A-07). Carbon 핫키라서 손쉬운 사용 권한이 필요 없다.
/// 사용자 재지정 UI가 필요해지면 KeyboardShortcuts 패키지로 바꾼다(PLAN 11.1).
final class HotKeyCenter {
    static let shared = HotKeyCenter()

    struct Combo: Hashable {
        let keyCode: UInt32
        let modifiers: UInt32

        static func optionCommand(_ keyCode: Int) -> Combo {
            Combo(keyCode: UInt32(keyCode), modifiers: UInt32(optionKey | cmdKey))
        }
    }

    private var actions: [UInt32: () -> Void] = [:]
    private var refs: [UInt32: EventHotKeyRef] = [:]
    private var nextID: UInt32 = 1
    private var handlerRef: EventHandlerRef?
    private let log = Logger(subsystem: "com.me.meari", category: "ui")

    private init() {}

    /// 등록에 실패하면(다른 앱이 이미 쓰는 조합 등) false.
    @discardableResult
    func register(_ combo: Combo, name: String, action: @escaping () -> Void) -> Bool {
        installHandlerIfNeeded()
        let id = nextID
        nextID += 1
        var ref: EventHotKeyRef?
        let hotKeyID = EventHotKeyID(signature: Self.signature, id: id)
        let status = RegisterEventHotKey(combo.keyCode, combo.modifiers, hotKeyID, GetEventDispatcherTarget(), 0, &ref)
        guard status == noErr, let ref else {
            log.error("단축키 등록 실패: \(name, privacy: .public) status=\(status)")
            return false
        }
        refs[id] = ref
        actions[id] = action
        return true
    }

    func unregisterAll() {
        for ref in refs.values { UnregisterEventHotKey(ref) }
        refs.removeAll()
        actions.removeAll()
    }

    fileprivate func fire(_ id: UInt32) {
        actions[id]?()
    }

    private static let signature: OSType = 0x4D45_4152 // 'MEAR'

    private func installHandlerIfNeeded() {
        guard handlerRef == nil else { return }
        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        let status = InstallEventHandler(GetEventDispatcherTarget(), { _, event, _ in
            var hotKeyID = EventHotKeyID()
            let result = GetEventParameter(
                event,
                EventParamName(kEventParamDirectObject),
                EventParamType(typeEventHotKeyID),
                nil,
                MemoryLayout<EventHotKeyID>.size,
                nil,
                &hotKeyID
            )
            guard result == noErr, hotKeyID.signature == HotKeyCenter.signature else { return OSStatus(eventNotHandledErr) }
            let id = hotKeyID.id
            // Carbon 이벤트는 메인 스레드 런루프에서 온다.
            MainActor.assumeIsolated {
                HotKeyCenter.shared.fire(id)
            }
            return noErr
        }, 1, &spec, nil, &handlerRef)
        if status != noErr {
            log.error("핫키 이벤트 처리기 설치 실패 status=\(status)")
        }
    }
}
