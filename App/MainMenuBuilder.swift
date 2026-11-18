import AppKit

/// 라이브러리 창이 앞에 있을 때 보이는 앱 메뉴. 편집 메뉴가 있어야 텍스트 칸에서 ⌘C·⌘V가 동작한다.
enum MainMenuBuilder {
    static func make(target: AppDelegate) -> NSMenu {
        let main = NSMenu()

        let appMenu = NSMenu(title: "메아리")
        appMenu.addItem(withTitle: "메아리에 관하여", action: #selector(NSApplication.orderFrontStandardAboutPanel(_:)), keyEquivalent: "")
        appMenu.addItem(.separator())
        let settings = appMenu.addItem(withTitle: "설정…", action: #selector(AppDelegate.menuOpenSettings), keyEquivalent: ",")
        settings.target = target
        appMenu.addItem(.separator())
        let services = appMenu.addItem(withTitle: "서비스", action: nil, keyEquivalent: "")
        let servicesMenu = NSMenu(title: "서비스")
        services.submenu = servicesMenu
        NSApp.servicesMenu = servicesMenu
        appMenu.addItem(.separator())
        appMenu.addItem(withTitle: "메아리 가리기", action: #selector(NSApplication.hide(_:)), keyEquivalent: "h")
        let hideOthers = appMenu.addItem(withTitle: "기타 가리기", action: #selector(NSApplication.hideOtherApplications(_:)), keyEquivalent: "h")
        hideOthers.keyEquivalentModifierMask = [.option, .command]
        appMenu.addItem(withTitle: "모두 보기", action: #selector(NSApplication.unhideAllApplications(_:)), keyEquivalent: "")
        appMenu.addItem(.separator())
        appMenu.addItem(withTitle: "메아리 종료", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        add(appMenu, to: main)

        let fileMenu = NSMenu(title: "파일")
        let ask = fileMenu.addItem(withTitle: "메아리에게 묻기…", action: #selector(AppDelegate.menuOpenAsk), keyEquivalent: "k")
        ask.keyEquivalentModifierMask = [.option, .command]
        ask.target = target
        fileMenu.addItem(.separator())
        fileMenu.addItem(withTitle: "창 닫기", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        add(fileMenu, to: main)

        let editMenu = NSMenu(title: "편집")
        editMenu.addItem(withTitle: "실행 취소", action: Selector(("undo:")), keyEquivalent: "z")
        let redo = editMenu.addItem(withTitle: "실행 복귀", action: Selector(("redo:")), keyEquivalent: "z")
        redo.keyEquivalentModifierMask = [.shift, .command]
        editMenu.addItem(.separator())
        editMenu.addItem(withTitle: "오려두기", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        editMenu.addItem(withTitle: "복사하기", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        editMenu.addItem(withTitle: "붙여넣기", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        editMenu.addItem(withTitle: "모두 선택", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        add(editMenu, to: main)

        let viewMenu = NSMenu(title: "보기")
        let sidebar = viewMenu.addItem(withTitle: "사이드바 보기/가리기", action: #selector(NSSplitViewController.toggleSidebar(_:)), keyEquivalent: "s")
        sidebar.keyEquivalentModifierMask = [.control, .command]
        let fullScreen = viewMenu.addItem(withTitle: "전체 화면 시작", action: #selector(NSWindow.toggleFullScreen(_:)), keyEquivalent: "f")
        fullScreen.keyEquivalentModifierMask = [.control, .command]
        add(viewMenu, to: main)

        let recordMenu = NSMenu(title: "녹음")
        let record = recordMenu.addItem(withTitle: "녹음 시작/종료", action: #selector(AppDelegate.menuToggleRecording), keyEquivalent: "r")
        record.keyEquivalentModifierMask = [.option, .command]
        record.target = target
        let pause = recordMenu.addItem(withTitle: "일시정지/재개", action: #selector(AppDelegate.menuTogglePause), keyEquivalent: "p")
        pause.keyEquivalentModifierMask = [.option, .command]
        pause.target = target
        add(recordMenu, to: main)

        let windowMenu = NSMenu(title: "윈도우")
        windowMenu.addItem(withTitle: "최소화", action: #selector(NSWindow.performMiniaturize(_:)), keyEquivalent: "m")
        windowMenu.addItem(withTitle: "확대/축소", action: #selector(NSWindow.performZoom(_:)), keyEquivalent: "")
        windowMenu.addItem(.separator())
        windowMenu.addItem(withTitle: "모두 앞으로 가져오기", action: #selector(NSApplication.arrangeInFront(_:)), keyEquivalent: "")
        add(windowMenu, to: main)
        NSApp.windowsMenu = windowMenu

        return main
    }

    private static func add(_ menu: NSMenu, to main: NSMenu) {
        let item = NSMenuItem(title: menu.title, action: nil, keyEquivalent: "")
        item.submenu = menu
        main.addItem(item)
    }
}
