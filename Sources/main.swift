import AppKit
import ServiceManagement
import UserNotifications

let home = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
    .appendingPathComponent("MacFit", isDirectory: true)

/// "1.1 (2026-12-04 14:30)". 만든 시각까지 있어 같은 번호라도 구분된다.
let appVersion: String = {
    let i = Bundle.main.infoDictionary ?? [:]
    return "\(i["CFBundleShortVersionString"] as? String ?? "?") (\(i["MFBuildDate"] as? String ?? L("개발용", "dev")))"
}()

func writeReport(_ store: Store, to url: URL) throws {
    let m = Machine()
    let tpl = try String(contentsOf: Bundle.main.url(forResource: "report", withExtension: "html")
                         ?? URL(fileURLWithPath: "Resources/report.html"), encoding: .utf8)
    let r = Advisor.report(samples: try store.samples(), apps: try store.apps(), oldDays: try store.oldDays(),
                           machine: "\(m.chip) · RAM \(m.ramGB)GB · macOS \(m.os.majorVersion).\(m.os.minorVersion)",
                           ramGB: m.ramGB, cores: m.cores, diskGB: m.diskGB)
    let links = try? Data(contentsOf: Bundle.main.url(forResource: "links", withExtension: "json")
                          ?? URL(fileURLWithPath: "Resources/links.json"))
    try ReportPage.html(r, template: tpl, version: appVersion, links: links).write(to: url, atomically: true, encoding: .utf8)
}

func consentText() -> String {
    L("""
        새 맥북에 필요한 사양을 알아보기 위해 30초마다 기록합니다.

        기록하는 것: 앱 이름, CPU·GPU·RAM 사용량, 발열 단계, 저장 공간 사용량
        기록하지 않는 것: 창 제목, 방문한 사이트, 입력 내용, 파일 이름

        기록은 이 맥북에만 저장되고 인터넷으로 보내지 않습니다. 메뉴 막대에서 언제든 멈추거나 지울 수 있습니다.

        업데이트 확인을 위해 하루 한 번 GitHub에 최신 버전 번호만 물어봅니다. 메뉴에서 끌 수 있습니다.
        """, """
        MacFit takes a snapshot every 30 seconds to work out what your next MacBook needs.

        Recorded: app names, CPU, GPU and RAM use, heat level, storage used
        Never recorded: window titles, websites, what you type, file names

        Your records stay on this Mac and are never sent anywhere. You can pause or erase them anytime from the menu bar.

        Once a day MacFit asks GitHub for the latest version number, so it can tell you about updates. You can turn this off in the menu.
        """)
}

/// 팝업 버튼의 동작을 클로저로 받는다.
final class LangPick: NSObject {
    let f: () -> Void
    init(_ f: @escaping () -> Void) { self.f = f }
    @objc func changed() { f() }
}

final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate, UNUserNotificationCenterDelegate {
    private var item: NSStatusItem!
    private let status = NSMenuItem(title: "", action: nil, keyEquivalent: "")
    private var pauseItem: NSMenuItem!, loginItem: NSMenuItem!, autoUpdateItem: NSMenuItem!
    private var newRelease: Updater.Release?          // 메인 스레드에서만 접근
    private var updateTimer: Timer?
    private var autoUpdate: Bool { UserDefaults.standard.object(forKey: "autoUpdate") as? Bool ?? true }
    private let db = DispatchQueue(label: "macfit.db", qos: .utility)
    private var store: Store!
    private var collector: Collector!
    private var lastCompact = 0.0, lastReadyCheck = 0.0   // db 큐에서만 접근
    private var readyUnseen: Bool {      // 결과가 준비됐지만 아직 리포트를 열지 않음
        UserDefaults.standard.bool(forKey: "ready") && !UserDefaults.standard.bool(forKey: "readySeen")
    }
    private var paused = false, showingStatus = false
    private var lastError: String?      // 메인 스레드에서만 접근
    private var lastSaved: Date?

    func applicationDidFinishLaunching(_ n: Notification) {
        // 두 개가 동시에 돌면 기록이 두 배로 쌓인다.
        let mine = NSRunningApplication.runningApplications(withBundleIdentifier: Bundle.main.bundleIdentifier ?? "")
        if mine.count > 1 { NSApp.terminate(nil); return }
        do {
            try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true,
                                                    attributes: [.posixPermissions: 0o700])
            store = try Store(path: home.appendingPathComponent("usage.db").path)
        } catch { alert(L("기록 파일을 열 수 없습니다", "Can't open the usage file"), error.localizedDescription); NSApp.terminate(nil); return }

        guard consent() else { NSApp.terminate(nil); return }
        buildMenu()
        // 개발용: MACFIT_MENU_TEST=1이면 언어를 여러 번 바꿔 메뉴를 다시 만들고 결과를 남긴 뒤 끝낸다. 설정은 바꾸지 않는다.
        if ProcessInfo.processInfo.environment["MACFIT_MENU_TEST"] == "1" {
            let keep = isKorean
            for _ in 0..<6 { isKorean.toggle(); buildMenu() }
            newRelease = Updater.Release(version: "9.9.9", page: Updater.releasesPage); buildMenu()
            let upd = item.menu?.items.contains { $0.title.contains("9.9.9") } ?? false
            newRelease = nil
            isKorean = keep; buildMenu()
            let ok = item.menu?.items.first === status && item.button != nil && upd
            try? "menu ok=\(ok) items=\(item.menu?.items.count ?? 0)".write(toFile: NSTemporaryDirectory() + "macfit-menu-test.txt", atomically: true, encoding: .utf8)
            NSApp.terminate(nil); return
        }
        let center = UNUserNotificationCenter.current()
        center.delegate = self
        center.requestAuthorization(options: [.alert, .sound]) { _, _ in }
        collector = Collector { [weak self] s, apps in
            guard let self else { return }
            self.db.async {
                do {
                    try self.store.insert([(s, apps)])
                    // 하루에 한 번, 그리고 켤 때 오래된 기록을 줄인다.
                    if s.ts - self.lastCompact > 86400 { self.lastCompact = s.ts; try self.store.compact(now: s.ts) }
                    if s.ts - self.lastReadyCheck > 1800 { self.lastReadyCheck = s.ts; try self.checkReady() }
                    self.saved(nil)
                }
                catch { self.saved(error.localizedDescription) }
            }
        }
        collector.start()
        // 켠 직후에는 조용히 있다가, 그 뒤로 한 시간마다 하루가 지났는지 보고 확인한다.
        updateTimer = Timer.scheduledTimer(withTimeInterval: 3600, repeats: true) { [weak self] _ in self?.autoCheck() }
        DispatchQueue.main.asyncAfter(deadline: .now() + 120) { [weak self] in self?.autoCheck() }
    }
    private func saved(_ err: String?) {
        DispatchQueue.main.async { self.lastError = err; if err == nil { self.lastSaved = Date() } }
    }

    /// 기록이 충분해지면 한 번만 알린다. db 큐에서 부른다.
    private func checkReady() throws {
        guard !UserDefaults.standard.bool(forKey: "ready") else { return }
        let p = try store.progress()
        guard Advisor.ready(hours: p.hours, days: p.days) else { return }
        UserDefaults.standard.set(true, forKey: "ready")
        DispatchQueue.main.async { self.refreshIcon() }   // 알림이 꺼져 있어도 아이콘으로 알 수 있다
        let c = UNMutableNotificationContent()
        c.title = L("맥북 사양 결과가 나왔어요", "Your MacBook spec report is ready")
        c.body = L("\(p.days)일 동안의 기록으로 새 맥북에 필요한 사양을 정리했습니다. 눌러서 확인하세요.",
                   "Based on \(p.days) days of use, here is what your next MacBook needs. Click to see it.")
        c.sound = .default
        UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: "ready", content: c, trigger: nil))
    }
    func userNotificationCenter(_ c: UNUserNotificationCenter, didReceive r: UNNotificationResponse,
                                withCompletionHandler done: @escaping () -> Void) {
        let id = r.notification.request.identifier
        DispatchQueue.main.async {
            if id == "update" { NSWorkspace.shared.open(self.newRelease?.page ?? Updater.releasesPage) } else { self.openReport() }
            done()
        }
    }
    func userNotificationCenter(_ c: UNUserNotificationCenter, willPresent n: UNNotification,
                                withCompletionHandler done: @escaping (UNNotificationPresentationOptions) -> Void) {
        done([.banner, .list, .sound])
    }

    private func consent() -> Bool {
        if UserDefaults.standard.bool(forKey: "consented") { return true }
        let a = NSAlert()
        a.messageText = L("맥북 사용량을 기록할까요?", "Record how you use this Mac?")
        a.informativeText = consentText()
        a.addButton(withTitle: L("기록 시작", "Start Recording"))
        a.addButton(withTitle: L("취소", "Cancel"))
        let box = NSButton(checkboxWithTitle: L("맥을 켤 때 자동으로 실행", "Open automatically when the Mac starts"), target: nil, action: nil)
        box.state = .on; box.sizeToFit()
        // 언어는 처음부터 고를 수 있게 한다. 바꾸면 창 글자도 바로 바뀐다.
        let lang = NSPopUpButton(frame: .zero, pullsDown: false)
        lang.addItems(withTitles: ["English", "한국어"])
        lang.selectItem(at: isKorean ? 1 : 0)
        let langLabel = NSTextField(labelWithString: "Language / 언어")
        let row = NSStackView(views: [langLabel, lang]); row.spacing = 8
        let stack = NSStackView(views: [row, box]); stack.orientation = .vertical; stack.alignment = .leading; stack.spacing = 10
        stack.frame = NSRect(x: 0, y: 0, width: 320, height: 56)
        a.accessoryView = stack
        let texts = { [weak a] in
            guard let a else { return }
            a.messageText = L("맥북 사용량을 기록할까요?", "Record how you use this Mac?")
            a.informativeText = consentText()
            a.buttons[0].title = L("기록 시작", "Start Recording"); a.buttons[1].title = L("취소", "Cancel")
            box.title = L("맥을 켤 때 자동으로 실행", "Open automatically when the Mac starts")
            a.layout()
        }
        let pick = LangPick { setLanguage(korean: lang.indexOfSelectedItem == 1); texts() }
        lang.target = pick; lang.action = #selector(LangPick.changed)
        objc_setAssociatedObject(lang, "pick", pick, .OBJC_ASSOCIATION_RETAIN)
        NSApp.activate(ignoringOtherApps: true)
        guard a.runModal() == .alertFirstButtonReturn else { return false }
        UserDefaults.standard.set(true, forKey: "consented")
        setLanguage(korean: isKorean)    // 고른 언어를 저장한다
        if box.state == .on { setLogin(true) }
        return true
    }
    private func setLogin(_ on: Bool) {
        do { if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() } }
        catch { alert(L("자동 실행을 바꾸지 못했습니다", "Couldn't change the login item"),
                      L("시스템 설정 > 일반 > 로그인 항목에서 직접 추가해 주세요.", "Add it yourself in System Settings > General > Login Items.") + "\n\(error.localizedDescription)") }
    }

    private func buildMenu() {
        // 아이콘은 한 번만 만든다. 지우고 다시 만들면 macOS가 새 항목으로 보고 메뉴 막대에서 숨길 수 있다.
        if item == nil { item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength) }
        item.autosaveName = "MacFit"
        refreshIcon()
        status.menu?.removeItem(status)   // 메뉴 항목은 한 메뉴에만 들어갈 수 있다. 옛 메뉴에서 먼저 뺀다.
        let m = NSMenu(); m.delegate = self
        func add(_ t: String, _ s: Selector) -> NSMenuItem {
            let i = NSMenuItem(title: t, action: s, keyEquivalent: ""); i.target = self; m.addItem(i); return i
        }
        m.addItem(status)
        if let r = newRelease {
            _ = add(L("새 버전 \(r.version) 받기…", "Get Version \(r.version)…"), #selector(openUpdate))
        }
        m.addItem(.separator())
        _ = add(L("리포트 보기", "Open Report"), #selector(openReport))
        let send = NSMenuItem(title: L("리포트 보내기", "Send Report"), action: nil, keyEquivalent: ""), sub = NSMenu()
        for (t, a) in [(L("맥으로 (펼쳐 볼 수 있는 파일)…", "To a Mac (interactive file)…"), #selector(sendToMac)),
                       (L("휴대폰으로 (PDF)…", "To a Phone (PDF)…"), #selector(sendToPhone))] {
            let i = NSMenuItem(title: t, action: a, keyEquivalent: ""); i.target = self; sub.addItem(i)
        }
        send.submenu = sub; m.addItem(send)
        m.addItem(.separator())
        pauseItem = add(L("기록 멈추기", "Pause Recording"), #selector(togglePause))
        loginItem = add(L("맥을 켤 때 자동 실행", "Open at Login"), #selector(toggleLogin))
        _ = add(L("기록 모두 지우기…", "Erase All Records…"), #selector(wipe))
        m.addItem(.separator())
        m.addItem(NSMenuItem(title: L("버전", "Version") + " \(appVersion)", action: nil, keyEquivalent: ""))
        _ = add(L("업데이트 확인…", "Check for Updates…"), #selector(checkUpdateNow))
        autoUpdateItem = add(L("자동으로 업데이트 확인", "Check for Updates Automatically"), #selector(toggleAutoUpdate))
        _ = add(L("종료", "Quit"), #selector(quit))
        m.addItem(.separator())
        let langItem = NSMenuItem(title: "Language / 언어", action: nil, keyEquivalent: ""), lm = NSMenu()
        for (t, ko) in [("English", false), ("한국어", true)] {
            let i = NSMenuItem(title: t, action: #selector(pickLanguage(_:)), keyEquivalent: "")
            i.target = self; i.tag = ko ? 1 : 0; i.state = isKorean == ko ? .on : .off; lm.addItem(i)
        }
        langItem.submenu = lm; m.addItem(langItem)
        item.menu = m
    }
    @objc private func pickLanguage(_ i: NSMenuItem) {
        setLanguage(korean: i.tag == 1)
        // 메뉴를 닫은 뒤 같은 아이콘에 새 언어의 메뉴를 붙인다. 리포트는 다음에 열 때 바뀐다.
        DispatchQueue.main.async { self.buildMenu() }
    }
    private func refreshIcon() {
        guard let b = item.button else { return }
        b.image = IconArt.menuBar()
        b.setAccessibilityLabel("MacFit")
        b.appearsDisabled = paused               // 멈추면 흐리게
        b.title = readyUnseen ? L(" 결과", " Result") : ""      // 결과가 나오면 글자를 붙인다
        b.imagePosition = readyUnseen ? .imageLeading : .imageOnly
    }
    func menuNeedsUpdate(_ menu: NSMenu) {
        status.title = statusText()
        pauseItem.title = paused ? L("기록 다시 시작", "Resume Recording") : L("기록 멈추기", "Pause Recording")
        loginItem.state = SMAppService.mainApp.status == .enabled ? .on : .off
        autoUpdateItem.state = autoUpdate ? .on : .off
    }

    // MARK: 업데이트
    /// 하루에 한 번만 묻는다. 새 버전마다 알림은 한 번만 보낸다.
    private func autoCheck() {
        let d = UserDefaults.standard, now = Date().timeIntervalSince1970
        guard autoUpdate, now - d.double(forKey: "lastUpdateCheck") > 86400 else { return }
        d.set(now, forKey: "lastUpdateCheck")
        Updater.fetch { res in
            guard case .success(let r) = res else { return }
            DispatchQueue.main.async {
                guard Updater.isNewer(r.version, than: Updater.current) else { self.setRelease(nil); return }
                self.setRelease(r)
                guard d.string(forKey: "notifiedVersion") != r.version else { return }
                d.set(r.version, forKey: "notifiedVersion")
                let c = UNMutableNotificationContent()
                c.title = L("MacFit 새 버전 \(r.version)이 나왔어요", "MacFit \(r.version) is available")
                c.body = L("눌러서 내려받으세요. 지금 쓰는 버전은 \(Updater.current)입니다.",
                           "Click to download it. You have \(Updater.current).")
                UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: "update", content: c, trigger: nil))
            }
        }
    }
    private func setRelease(_ r: Updater.Release?) {
        guard r?.version != newRelease?.version else { return }
        newRelease = r; buildMenu()
    }
    @objc private func checkUpdateNow() {
        Updater.fetch { res in
            DispatchQueue.main.async {
                UserDefaults.standard.set(Date().timeIntervalSince1970, forKey: "lastUpdateCheck")
                switch res {
                case .failure(let e):
                    self.alert(L("업데이트를 확인하지 못했습니다", "Couldn't check for updates"),
                               L("인터넷 연결을 확인하고 다시 시도해 주세요.", "Check your internet connection and try again.") + "\n\(e.localizedDescription)")
                case .success(let r) where Updater.isNewer(r.version, than: Updater.current):
                    self.setRelease(r)
                    let a = NSAlert()
                    a.messageText = L("새 버전 \(r.version)이 있습니다", "Version \(r.version) is available")
                    a.informativeText = L("지금 쓰는 버전은 \(Updater.current)입니다. 내려받은 새 앱을 응용 프로그램 폴더에 덮어쓰면 기록은 그대로 남습니다.",
                                          "You have \(Updater.current). Replace the app in Applications with the new one; your records are kept.")
                    a.addButton(withTitle: L("내려받기", "Download"))
                    a.addButton(withTitle: L("나중에", "Later")).keyEquivalent = "\u{1b}"
                    NSApp.activate(ignoringOtherApps: true)
                    if a.runModal() == .alertFirstButtonReturn { NSWorkspace.shared.open(r.page) }
                case .success:
                    self.setRelease(nil)
                    self.alert(L("최신 버전입니다", "You're up to date"),
                               L("MacFit \(Updater.current)이 가장 새 버전입니다.", "MacFit \(Updater.current) is the newest version."))
                }
            }
        }
    }
    @objc private func openUpdate() { NSWorkspace.shared.open(newRelease?.page ?? Updater.releasesPage) }
    @objc private func toggleAutoUpdate() {
        UserDefaults.standard.set(!autoUpdate, forKey: "autoUpdate")
        if autoUpdate { UserDefaults.standard.removeObject(forKey: "lastUpdateCheck"); autoCheck() }
    }

    /// 켜져 있을 때 앱을 다시 열면 상태 창을 띄운다. 메뉴 막대 아이콘이 숨겨져 있어도 쓸 수 있다.
    func applicationShouldHandleReopen(_ app: NSApplication, hasVisibleWindows: Bool) -> Bool {
        guard item != nil, !showingStatus else { return false }
        showingStatus = true
        DispatchQueue.main.async { self.showStatus(); self.showingStatus = false }
        return false
    }
    private func showStatus() {
        let a = NSAlert()
        a.messageText = L("MacFit이 켜져 있습니다", "MacFit is running")
        a.informativeText = "\(statusText())\n" + L("버전", "Version") + " \(appVersion)\n\n"
            + L("메뉴 막대에 아이콘이 안 보이면 메뉴 막대 설정에서 MacFit을 켜 주세요. 아이콘이 없어도 기록은 계속됩니다.",
                "If the menu bar icon is missing, turn MacFit on in Menu Bar settings. Recording continues either way.")
        a.addButton(withTitle: L("리포트 보기", "Open Report"))
        a.addButton(withTitle: L("닫기", "Close")).keyEquivalent = "\u{1b}"
        a.addButton(withTitle: L("메뉴 막대 설정 열기", "Open Menu Bar Settings"))
        NSApp.activate(ignoringOtherApps: true)
        switch a.runModal() {
        case .alertFirstButtonReturn: openReport()
        case .alertThirdButtonReturn:
            NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.ControlCenter-Settings.extension")!)
        default: break
        }
    }
    private func statusText() -> String {
        if let e = lastError { return L("저장 실패: ", "Couldn't save: ") + e }
        if readyUnseen { return L("결과가 나왔습니다. 리포트를 열어 보세요", "Your result is ready. Open the report") }
        if paused { return L("기록을 멈췄습니다", "Recording paused") }
        if let t = lastSaved {
            let f = DateFormatter(); f.dateFormat = "HH:mm:ss"
            return L("기록 중 · 마지막 저장 ", "Recording · last saved ") + f.string(from: t)
        }
        return L("기록 준비 중", "Getting ready")
    }

    /// 기록이 쌓이면 계산에 RAM을 수백 MB 쓰므로, 끝나면 사라지는 별도 프로세스에서 만든다.
    private func buildReport(_ then: @escaping (URL) -> Void) {
        let url = home.appendingPathComponent("report.html")
        let p = Process(), err = Pipe()
        p.executableURL = Bundle.main.executableURL
        p.arguments = ["--report", home.appendingPathComponent("usage.db").path, url.path]
        p.standardError = err
        p.terminationHandler = { p in
            let msg = String(decoding: err.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
            DispatchQueue.main.async {
                if p.terminationStatus == 0 { then(url) } else { self.alert(L("리포트를 만들지 못했습니다", "Couldn't make the report"), msg) }
            }
        }
        do { try p.run() } catch { alert(L("리포트를 만들지 못했습니다", "Couldn't make the report"), error.localizedDescription) }
    }
    @objc private func openReport() {
        buildReport { url in
            NSWorkspace.shared.open(url)
            if UserDefaults.standard.bool(forKey: "ready") {
                UserDefaults.standard.set(true, forKey: "readySeen"); self.refreshIcon()
            }
        }
    }

    /// 받는 사람이 알아보기 쉬운 이름으로 임시 폴더에 둔다.
    private func shareFile(_ ext: String) throws -> URL {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("MacFit", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let f = DateFormatter(); f.locale = Locale(identifier: "en_US_POSIX"); f.dateFormat = "yyyy-MM-dd"
        let u = dir.appendingPathComponent(L("맥북 리포트", "MacBook Report") + " \(f.string(from: Date())).\(ext)")
        try? FileManager.default.removeItem(at: u)
        return u
    }
    @objc private func sendToMac() {
        buildReport { url in
            do { let u = try self.shareFile("html"); try FileManager.default.copyItem(at: url, to: u); self.share(u) }
            catch { self.alert(L("리포트를 보내지 못했습니다", "Couldn't send the report"), error.localizedDescription) }
        }
    }
    @objc private func sendToPhone() {
        buildReport { url in
            do {
                let u = try self.shareFile("pdf")
                PDFMaker().make(from: url, to: u) { e in
                    if let e { self.alert(L("PDF를 만들지 못했습니다", "Couldn't make the PDF"), e.localizedDescription) } else { self.share(u) }
                }
            } catch { self.alert(L("리포트를 보내지 못했습니다", "Couldn't send the report"), error.localizedDescription) }
        }
    }
    private func share(_ url: URL) {
        guard let b = item.button else { return }
        NSApp.activate(ignoringOtherApps: true)
        NSSharingServicePicker(items: [url]).show(relativeTo: b.bounds, of: b, preferredEdge: .minY)
    }
    @objc private func togglePause() {
        paused.toggle()
        if paused { collector.stop() } else { collector.start() }
        refreshIcon()
    }
    @objc private func toggleLogin() { setLogin(SMAppService.mainApp.status != .enabled) }
    @objc private func wipe() {
        let a = NSAlert()
        a.messageText = L("기록을 모두 지울까요?", "Erase all records?")
        a.informativeText = L("지금까지 쌓인 사용량과 리포트가 사라지며 되돌릴 수 없습니다.", "All recorded usage and the report will be deleted. This can't be undone.")
        a.addButton(withTitle: L("취소", "Cancel"))
        a.addButton(withTitle: L("지우기", "Erase")).hasDestructiveAction = true
        NSApp.activate(ignoringOtherApps: true)
        guard a.runModal() == .alertSecondButtonReturn else { return }
        db.async {
            do {
                try self.store.wipe()
                for k in ["ready", "readySeen"] { UserDefaults.standard.removeObject(forKey: k) }
                DispatchQueue.main.async { self.refreshIcon() }
                try? FileManager.default.removeItem(at: home.appendingPathComponent("report.html"))
            } catch { self.saved(error.localizedDescription) }
        }
    }
    @objc private func quit() { NSApp.terminate(nil) }
    private func alert(_ t: String, _ m: String) {
        let a = NSAlert(); a.messageText = t; a.informativeText = m
        NSApp.activate(ignoringOtherApps: true); a.runModal()
    }
}

// 개발용: MacFit --collect <초> <db>, MacFit --report <db> <html>, --pdf <html> <pdf>, MacFit --login status|on|off
let args = CommandLine.arguments
if args.count == 4, args[1] == "--collect", let sec = Double(args[2]) {
    let store = try Store(path: args[3])
    let c = Collector { s, apps in
        do { try store.insert([(s, apps)]) } catch { print("저장 실패: \(error.localizedDescription)"); exit(1) }
    }
    c.start()
    RunLoop.main.run(until: Date().addingTimeInterval(sec))
    c.stop()
} else if args.count == 4, args[1] == "--report" {
    do { try writeReport(try Store(path: args[2]), to: URL(fileURLWithPath: args[3])) }
    catch { FileHandle.standardError.write(Data(error.localizedDescription.utf8)); exit(1) }
} else if args.count == 4, args[1] == "--pdf" {
    var result: Error??
    PDFMaker().make(from: URL(fileURLWithPath: args[2]), to: URL(fileURLWithPath: args[3])) { result = .some($0) }
    while result == nil { RunLoop.main.run(until: Date().addingTimeInterval(0.1)) }
    if let e = result! { print(e.localizedDescription); exit(1) }
} else if args.count == 2, args[1] == "--check-update" {
    var done = false
    Updater.fetch { r in
        switch r {
        case .success(let x): print("latest \(x.version) current \(Updater.current) newer \(Updater.isNewer(x.version, than: Updater.current)) \(x.page)")
        case .failure(let e): print("failed \(e.localizedDescription)")
        }
        done = true
    }
    while !done { RunLoop.main.run(until: Date().addingTimeInterval(0.1)) }
} else if args.count == 3, args[1] == "--iconset" {
    try IconArt.writeIconset(URL(fileURLWithPath: args[2]))
} else if args.count == 3, args[1] == "--login" {   // status, on, off
    do {
        if args[2] == "on" { try SMAppService.mainApp.register() }
        if args[2] == "off" { try SMAppService.mainApp.unregister() }
        print(SMAppService.mainApp.status == .enabled ? "on" : "off")
    } catch { print("실패: \(error.localizedDescription)"); exit(1) }
} else {
    let app = NSApplication.shared
    let delegate = AppDelegate()
    app.delegate = delegate
    app.setActivationPolicy(.accessory)
    app.run()
}
