#if DEBUG
import AppKit

/// 개발 확인용: 창 내용을 PNG로 저장한다. `-MeariSnapshotDir <폴더>`로 실행할 때만 동작한다.
/// 화면 캡처가 아니라 뷰 그리기라서 머티리얼(유리·흐림)은 찍히지 않는다. 레이아웃·글자 확인용이다.
enum DebugSnapshot {
    static var directory: URL? {
        UserDefaults.standard.string(forKey: "MeariSnapshotDir").map { URL(fileURLWithPath: $0, isDirectory: true) }
    }

    static func write(_ window: NSWindow?, name: String) {
        guard let directory, let window, let view = window.contentView?.superview ?? window.contentView else { return }
        view.layoutSubtreeIfNeeded()
        let bounds = view.bounds
        guard let rep = view.bitmapImageRepForCachingDisplay(in: bounds) else { return }
        view.cacheDisplay(in: bounds, to: rep)
        // 머티리얼이 빠진 자리를 창 배경색으로 채워 글자가 보이게 한다.
        let image = NSImage(size: bounds.size, flipped: false) { rect in
            (view.effectiveAppearance.isDark ? NSColor(white: 0.16, alpha: 1) : NSColor(white: 0.96, alpha: 1)).setFill()
            rect.fill()
            rep.draw(in: rect)
            return true
        }
        guard let tiff = image.tiffRepresentation,
              let bitmap = NSBitmapImageRep(data: tiff),
              let png = bitmap.representation(using: .png, properties: [:]) else { return }
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try? png.write(to: directory.appendingPathComponent("\(name).png"))
    }
}

private extension NSAppearance {
    var isDark: Bool { bestMatch(from: [.aqua, .darkAqua]) == .darkAqua }
}
#endif
