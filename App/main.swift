import AppKit

// AppKit 수명주기로 시작한다. 메뉴바 아이콘·패널·창 제어를 직접 다루기 위해서다 (PLAN A-02).
let app = NSApplication.shared
let appDelegate = AppDelegate()
app.delegate = appDelegate
app.run()
