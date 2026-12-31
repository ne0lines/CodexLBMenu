// Compiled in the same source file as the private AppKit controllers by test.sh.
extension SettingsWindowController {
    func inspectTabs() throws {
        var db: OpaquePointer?
        precondition(sqlite3_open(":memory:", &db) == SQLITE_OK)
        defer { sqlite3_close(db) }
        precondition(sqlite3_exec(db, """
            CREATE TABLE request_logs(id INTEGER PRIMARY KEY,account_id,request_kind,status,deleted_at,requested_at);
            INSERT INTO request_logs VALUES (1,'a','normal','success',NULL,1),(2,'b','normal','success',NULL,2),
            (3,'a','warmup','success',NULL,3),(4,'a','normal','error',NULL,4),(5,'a','normal','success',5,5);
            """, nil, nil, nil) == SQLITE_OK)
        precondition(AccountActivity.latest(in: db!) == "b")
        let data = Data("""
        [{"accountId":"1","usage":{"primaryRemainingPercent":100,"secondaryRemainingPercent":91},"email":"example@example.org","alias":"Personal","displayName":"Example","planType":"plus","status":"active"},
         {"accountId":"2","email":"long-address-for-the-second-account@example.org","alias":"Work","displayName":"Work","planType":"pro","status":"rate_limited"},
         {"accountId":"3","email":"sample@example.org","alias":"Sample","displayName":"Sample","planType":"plus","status":"reauth_required"}]
        """.utf8)
        var sample = try JSONDecoder().decode([AccountSummary].self, from: data)
        precondition(sample[0].presentation.label == "Sleeping")
        sample[0].isCurrent = true
        precondition(sample[0].presentation.label == "Active" && sample[1].presentation.label == "Rate limited")
        updateAccounts(sample, running: true, ready: true, error: nil, flow: nil, starting: false,
                       main: MainAccount(digest: MainAccount.digest(for: "1"), reserve: 10, buffer: 6), saving: false)
        precondition(mainPopup.numberOfItems == 3 && mainPopup.isEnabled)
        precondition(mainPopup.selectedItem?.representedObject as? String == "1")
        precondition(reserveNote.stringValue.contains("16%") && !applyLimits.isEnabled)
        reserveField.stringValue = "15"
        marginField.stringValue = "8"
        updateLimitNote()
        precondition(reserveNote.stringValue.contains("23%") && applyLimits.isEnabled)
        marginField.stringValue = "85"
        updateLimitNote()
        precondition(!applyLimits.isEnabled)
        reserveField.stringValue = "10"
        marginField.stringValue = "6"
        updateLimitNote()
        precondition(!addButton.isEnabled && unlockButton.isHidden && forgetButton.isHidden)
        precondition(!window.isVisible)
        let policy = MainAccount(digest: MainAccount.digest(for: "1"), reserve: 10, buffer: 6)
        let copy = sample[0].forDisplay(policy)
        precondition(copy.usage?.primaryRemainingPercent == 84 && copy.usage?.secondaryRemainingPercent == 91)
        precondition(sample[0].usage?.primaryRemainingPercent == 100)
        precondition(sample[1].forDisplay(policy).withheld == 0)
        let response = try JSONDecoder().decode(OAuthStartResponse.self, from: Data("""
        {"method":"browser","flowId":"test","authorizationUrl":"https://example.org/sign-in"}
        """.utf8))
        let flow = ReauthFlow(accountId: "1", accountName: "Personal", response: response)
        updateAccounts(sample, running: true, ready: true, error: nil, flow: flow, starting: false,
                       main: policy, saving: false)
        precondition(!spinner.isHidden && engineLabel.stringValue.contains("Waiting for sign-in"))
        precondition(addOptions.itemTitles.contains("Paste Callback URL…") && !addButton.isEnabled)
        signedIn()
        precondition(engineLabel.stringValue == "✓ Signed in")
        updateAccounts(sample, running: true, ready: true, error: nil, flow: nil, starting: true,
                       main: policy, saving: false)
        updateAccounts(sample, running: true, ready: true, error: nil, flow: nil, starting: false,
                       main: policy, saving: false)
        precondition(spinner.isHidden && addOptions.itemTitles.contains("Use Device Code"))
        let root = window.contentView!
        precondition(tabs.tabViewType == .topTabsBezelBorder && tabs.numberOfTabViewItems == 4)
        for index in 0...3 {
            tabs.selectTabViewItem(at: index)
            precondition(tabs.selectedTabViewItem === tabs.tabViewItems[index])
            root.layoutSubtreeIfNeeded()
            root.displayIfNeeded()
            guard let bitmap = root.bitmapImageRepForCachingDisplay(in: root.bounds) else { fatalError() }
            root.cacheDisplay(in: root.bounds, to: bitmap)
            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: bitmap)
            root.effectiveAppearance.performAsCurrentDrawingAppearance { NSColor.windowBackgroundColor.setFill() }
            NSRect(origin: .zero, size: bitmap.size).fill(using: .destinationOver)
            NSGraphicsContext.restoreGraphicsState()
            let path = ".build/\(NSApp.appearance?.name == .darkAqua ? "dark-" : "")settings-\(index).png"
            try bitmap.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: path))
        }
        precondition(accountList.arrangedSubviews.count == 6 && accountList.frame.height > 100)
    }
}

@main
private enum SettingsSmoke {
    @MainActor static func main() async throws {
        precondition(MenuProfile.preview)
        _ = NSApplication.shared
        NSApp.appearance = NSAppearance(named: .aqua)
        let controller = SettingsWindowController(settings: SettingsStore()) { _ in }
        try controller.inspectTabs()
        NSApp.appearance = NSAppearance(named: .darkAqua)
        try controller.inspectTabs()
        NSApp.appearance = NSAppearance(named: .aqua)
        let temp = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: temp, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: temp) }
        let library = SoundLibrary(directory: temp.appendingPathComponent("sounds"))
        let source = temp.appendingPathComponent("My own sample.wav")
        let format = AVAudioFormat(standardFormatWithSampleRate: 44100, channels: 1)!
        let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 4410)!
        buffer.frameLength = 4410
        buffer.floatChannelData![0].initialize(repeating: 0, count: 4410)
        try AVAudioFile(forWriting: source, settings: format.settings).write(from: buffer)
        for event in ResetEvent.allCases { try library.save(source, for: event) }
        try Data("invalid audio".utf8).write(to: source)
        do {
            try library.save(source, for: .weekly)
            fatalError("Invalid replacement accepted")
        } catch { }
        try library.remove(.fiveHour)
        precondition(FileManager.default.fileExists(atPath: source.path))
        try FileManager.default.removeItem(at: source)
        let reopened = SoundLibrary(directory: library.directory)
        let removed = try reopened.clip(.fiveHour)
        precondition(removed == nil)
        for event in [ResetEvent.weekly, .multiple, .announcement] {
            let sound = try reopened.clip(event)!
            let player = try sound.makePlayer()
            precondition(player.duration > 0 && sound.name == source.lastPathComponent)
        }
        let delegate = AppDelegate()
        try delegate.inspectMeters()
        print("PASS Accounts, General, Resets, Colors, custom audio import and persistence and combined meters")
        if CommandLine.arguments.contains("--check-accounts") {
            let snapshot = try await PreviewAccounts.load()
            print(snapshot.accounts.map { $0.presentation.label }.sorted())
            let counts = snapshot.accounts.map { quotaWindows(for: $0).count }
            print("Read-only preview: \(counts.count) accounts, \(counts.reduce(0, +)) quota windows")
            return
        }
        let resources = URL(fileURLWithPath: "build/CodexLBMenu.app/Contents/Resources", isDirectory: true)
        let engine = EmbeddedEngine(resources: resources)
        let client = CodexLBClient(settings: SettingsStore(), engine: engine)
        engine.onChange = { failure in
            if let failure { fatalError(failure) }
        }
        engine.start()
        defer { engine.stop() }
        while !engine.running { try await Task.sleep(nanoseconds: 100_000_000) }
        let session = try await client.getSession()
        let overview = try await client.fetchOverview()
        precondition(session.authenticated && session.role == "admin" && overview.accounts.isEmpty)
        print("PASS isolated embedded engine and native Swift client")
    }
}

extension AppDelegate {
    func inspectMeters() throws {
        let totals = [QuotaTotal([60, 50, 40]), QuotaTotal([0, 46, 0])]
        let now = Date()
        let countdown = FiveHourCountdown([(46, now.addingTimeInterval(3600)), (0, now.addingTimeInterval(720)), (0, nil)], now: now)
        let image = quotaMeterImage(totals.map { $0.fill }, totals: totals, countdown: countdown, meterStyle: .combined,
                                    colorMode: .full, labels: ["↻ 1h 2m   W", "5h"])
        precondition(image.size.width > 190 && image.size.height == 19)
        let rep = image.representations.last as! NSBitmapImageRep
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        NSColor.white.setFill()
        NSRect(origin: .zero, size: rep.size).fill(using: .destinationOver)
        NSGraphicsContext.restoreGraphicsState()
        try rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: ".build/meters.png"))
    }
}
