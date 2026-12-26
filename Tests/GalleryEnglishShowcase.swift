import AppKit
import CoreAudio
import PDFKit
import SwiftUI
import Testing
@testable import MyNotch

nonisolated let showcaseFolder = ProcessInfo.processInfo.environment["MYNOTCH_SHOWCASE"].map { URL(filePath: $0, directoryHint: .isDirectory) }

/// Renders all 20 English showcase screenshots for GitHub Pages (`site/screens/*.webp`).
@Suite(.serialized, .enabled(if: showcaseFolder != nil))
struct EnglishShowcaseGallery {
    private let pacific = TimeZone(identifier: "America/Los_Angeles")!
    private let fixedNow = Date(timeIntervalSince1970: 1_799_086_440) // 2027-01-04 10:14 PST

    private func snap(_ name: String, _ modules: [any NotchModule], size: PanelSize = .standard, wait: Duration = .milliseconds(350)) async throws {
        try await snapshot(name, modules, size: size, wait: wait, folder: showcaseFolder, language: .en, backdrop: nil)
    }

    private func makeTempDir(_ prefix: String) throws -> URL {
        let dir = FileManager.default.temporaryDirectory.appending(path: "MyNotchShowcase-\(prefix)-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    private func event(
        _ title: String, _ hour: Double, _ length: Double = 1, color: Color = .blue, place: String? = nil,
        link: Bool = false, allDay: Bool = false
    ) -> CalendarEvent {
        // 2027-01-04 00:00 PST
        let midnight = Date(timeIntervalSince1970: 1_799_049_600)
        let start = midnight + hour * 3600
        return CalendarEvent(
            id: "\(title)\(hour)", calendarID: "work", title: title, place: place,
            start: start, end: start + length * 3600, isAllDay: allDay, color: color,
            meetingURL: link ? URL(string: "https://zoom.us/j/123456") : nil)
    }

    private static nonisolated func showcaseCover() -> CGImage {
        let size = CGSize(width: 240, height: 240)
        let image = NSImage(size: size, flipped: false) { rect in
            NSGradient(colors: [
                NSColor(calibratedRed: 0.14, green: 0.25, blue: 0.56, alpha: 1),
                NSColor(calibratedRed: 0.29, green: 0.16, blue: 0.48, alpha: 1),
                NSColor(calibratedRed: 0.12, green: 0.56, blue: 0.48, alpha: 1),
            ])?.draw(in: rect, angle: 45)
            NSColor.white.withAlphaComponent(0.18).setFill()
            NSBezierPath(ovalIn: rect.insetBy(dx: 54, dy: 54)).fill()
            NSColor(white: 0.08, alpha: 0.55).setFill()
            NSBezierPath(ovalIn: rect.insetBy(dx: 92, dy: 92)).fill()
            return true
        }
        return image.cgImage(forProposedRect: nil, context: nil, hints: nil)!
    }

    private func makeMedia(cover: Bool = false) -> MediaModule {
        let spotify = FakeSpotify()
        spotify.state.withLock {
            $0.texts = ["pnam": "Midnight Signal", "pArt": "Mina Park", "pAlb": "City Lights", "aUrl": "https://i.scdn.co/image/a"]
            $0.numbers = ["pDur": 253_000, "pPos": 97, "pVol": 60]
        }
        let sampleLyrics: TrackLyrics = .synced([
            LyricLine(id: 0, time: 88, text: "City lights fading into quiet blue"),
            LyricLine(id: 1, time: 95, text: "Midnight signal calling back to you"),
            LyricLine(id: 2, time: 104, text: "Hold the rhythm till the morning breaks"),
        ])
        let module = MediaModule(
            transport: spotify.transport,
            defaults: MemoryDefaults(),
            fetchLyrics: { _ in sampleLyrics },
            fetchArtwork: { _ in Self.showcaseCover() })
        module.artwork.isEnabled = cover
        return module
    }

    private func makeTimer(dir: URL, startMinutes: Int = 90, advanceMinutes: Double = 17) -> (TimerModule, () -> Void) {
        var shift: TimeInterval = 0
        let module = TimerModule(
            notices: NoticeCenter(), directory: dir,
            alerts: TimerAlerts(authorize: { true }, notify: { _, _ in }, playSound: {}),
            now: { Date() + shift }, uptime: { Date().timeIntervalSince1970 + shift })
        module.start()
        module.startCountdown(minutes: startMinutes)
        shift += advanceMinutes * 60
        module.check()
        return (module, { module.stop() })
    }

    private func makeCalendar() -> CalendarModule {
        let fake = FakeCalendar()
        var state = FakeCalendar.State()
        state.events = [
            event("Design review", 10, color: .blue, place: "Studio 3B", link: true),
            event("Advisor check-in", 11.5, 0.5, color: .green, place: "Room 412", link: true),
            event("Lunch with Sam", 12.5, color: .pink),
            event("Report deadline", 18, 0, color: .blue),
            event("Sprint planning", 34, color: .purple, link: true),
            event("Conference travel", 72, 24, color: .orange, allDay: true),
        ]
        fake.state.withLock { $0 = state }
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = pacific
        return CalendarModule(
            notices: NoticeCenter(), source: fake.source, defaults: MemoryDefaults(), notificationCenters: [],
            now: { self.fixedNow }, calendar: { [cal] in cal }, open: { _ in true })
    }

    private func makeTasks(dir: URL) -> TasksModule {
        let defaults = MemoryDefaults()
        defaults.set(true, forKey: "tasks.reminders")
        defaults.set(["shopping"], forKey: "tasks.reminderLists")
        let fakeReminders = FakeReminders()
        fakeReminders.state.withLock {
            $0.reminders = [
                ReminderItem(id: "r1", title: "Buy coffee beans", list: "Groceries"),
                ReminderItem(id: "r2", title: "Send receipt", list: "Groceries", due: DateComponents(year: 2027, month: 1, day: 5)),
            ]
        }
        let module = TasksModule(
            directory: dir, source: fakeReminders.source, defaults: defaults,
            notificationCenters: [], now: { self.fixedNow }, timeZone: { self.pacific }, open: { _ in true })
        module.start()
        func day(_ d: Int, _ m: Int = 1) -> CalendarDay { CalendarDay(year: 2027, month: m, day: d) }
        for entry in [
            TaskEntry(title: "Pick up dry cleaning", completedAt: fixedNow),
            TaskEntry(title: "Share meeting notes", due: day(8)),
            TaskEntry(title: "Return books", due: day(2)),
            TaskEntry(title: "Draft study email"),
        ] { module.commit(entry, in: .checklist) }
        for entry in [
            TaskEntry(title: "CHI camera-ready", project: "Research", due: day(4)),
            TaskEntry(title: "Fellowship application", project: "Admin", due: day(2)),
            TaskEntry(title: "Thesis draft & slides", project: "Thesis", due: day(12)),
            TaskEntry(title: "Renew passport", due: day(3, 3)),
        ] { module.commit(entry, in: .deadlines) }
        return module
    }

    private func makeSystem() -> SystemModule {
        let sample = SampleResources()
        return SystemModule(
            notices: NoticeCenter(), defaults: MemoryDefaults(),
            power: FakePower(BatteryState(level: 82, power: .onBattery, minutes: 312)).source,
            readResources: sample.read, sampleSleep: sample.sleep, assertions: FakeAssertions().assertions, bluetooth: FakeBluetooth().system)
    }

    private func makeFile(_ dir: URL, _ name: String, size: Int) throws -> URL {
        let url = dir.appending(path: name)
        try Data().write(to: url)
        let handle = try FileHandle(forWritingTo: url)
        try handle.truncate(atOffset: UInt64(size))
        try handle.close()
        return url
    }

    private func makePDF(_ dir: URL, _ name: String) throws -> URL {
        let url = dir.appending(path: name)
        var box = CGRect(x: 0, y: 0, width: 420, height: 594)
        let context = try #require(CGContext(url as CFURL, mediaBox: &box, nil))
        for _ in 0..<3 {
            context.beginPDFPage(nil)
            context.setFillColor(gray: 0.15, alpha: 1)
            context.fill(CGRect(x: 50, y: 500, width: 240, height: 26))
            context.setFillColor(gray: 0.7, alpha: 1)
            for line in 0..<16 { context.fill(CGRect(x: 50, y: 460 - line * 26, width: line % 5 == 4 ? 180 : 320, height: 9)) }
            context.endPDFPage()
        }
        context.closePDF()
        return url
    }

    private func makePhoto(_ dir: URL, _ name: String, width: Int, height: Int, _ colors: [NSColor]) throws -> URL {
        let bitmap = try #require(NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: width, pixelsHigh: height, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true,
            isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0))
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: bitmap)
        NSGradient(colors: colors)?.draw(in: CGRect(x: 0, y: 0, width: width, height: height), angle: 60)
        NSGraphicsContext.restoreGraphicsState()
        let url = dir.appending(path: name)
        try #require(bitmap.representation(using: name.hasSuffix("png") ? .png : .jpeg, properties: [:])).write(to: url)
        return url
    }

    @Test func renderAll() async throws {
        let previousLanguage = L10n.language
        L10n.language = .en
        defer { L10n.language = previousLanguage }
        let root = try makeTempDir("root")
        defer { try? FileManager.default.removeItem(at: root) }

            // 1. home
            let mediaHome = makeMedia(cover: true)
            let (timerHome, stopTimerHome) = makeTimer(dir: root.appending(path: "timer-home"))
            let calHome = makeCalendar()
            let tasksHome = makeTasks(dir: root.appending(path: "tasks-home"))
            let sysHome = makeSystem()
            let homeModules: [any NotchModule] = [mediaHome, timerHome, calHome, tasksHome, sysHome]
            homeModules.forEach { $0.start() }
            try await snap("home", [HomeModule()] + homeModules, wait: .milliseconds(1200))
            homeModules.forEach { $0.stop() }
            stopTimerHome()

            // 2. media
            let media = makeMedia(cover: true)
            media.start()
            try await snap("media", [media])
            media.stop()

            // 3. files
            let fileDir = root.appending(path: "files-src")
            try FileManager.default.createDirectory(at: fileDir, withIntermediateDirectories: true)
            let notesDir = fileDir.appending(path: "Project Notes", directoryHint: .isDirectory)
            try FileManager.default.createDirectory(at: notesDir, withIntermediateDirectories: true)
            try Data("Notes".utf8).write(to: notesDir.appending(path: "summary.txt"))
            let shelfData = root.appending(path: "files-data")
            let tools = FileTools(fallback: fileDir, copy: { _ in }, recognize: { _ in "" })
            let shelf = ShelfModule(
                directory: shelfData, open: { _ in }, reveal: { _ in }, copy: { _ in true },
                tools: (view: { AnyView(ToolsView(shelf: $0, tools: tools)) }, stop: {}))
            let urls = [
                try makePDF(fileDir, "Q4-Report.pdf"),
                try makePhoto(fileDir, "Coast-Sunset.jpg", width: 1200, height: 800, [.systemOrange, .systemPink, .systemIndigo]),
                try makePhoto(fileDir, "Screenshot-2026-12-24.png", width: 900, height: 1200, [.systemTeal, .systemBlue]),
                try makeFile(fileDir, "Launch-Deck-Assets.zip", size: 248_000_000),
                try makeFile(fileDir, "Meeting-Minutes.docx", size: 38_400),
                notesDir,
                try makeFile(fileDir, "Budget-v3.xlsx", size: 91_000),
                try makeFile(fileDir, "Interview-Take-07.m4a", size: 18_300_000),
                try makePDF(fileDir, "Vendor-Contract.pdf"),
                try makeFile(fileDir, "metrics.csv", size: 4_200_000),
            ]
            shelf.start()
            shelf.receive(urls)
            try await waitUntil { shelf.items.count >= urls.count }
            shelf.deselect()
            try await snap("files", [shelf])
            shelf.stop()

            // 4. clipboard
            let clip = ClipboardFixture()
            defer { clip.cleanUp() }
            let realNow = Date()
            clip.clock.now = realNow
            clip.module.recordsImages = true
            try await clip.start()
            clip.clock.now = realNow - 2 * 86_400
            clip.frontmost = "com.apple.mail"
            await clip.copy("742 Market St, Floor 3, Room 304")
            clip.module.togglePin(try #require(clip.module.items.first))
            clip.clock.now = realNow - 86_400
            clip.frontmost = "com.apple.finder"
            await clip.copy("/Users/alex/Documents/2026/Keynote-Final.key")
            clip.clock.now = realNow - 7200
            clip.frontmost = "com.apple.dt.Xcode"
            await clip.copy("#5E5CE6")
            clip.clock.now = realNow - 3000
            clip.frontmost = "com.apple.Preview"
            let previewImg = NSImage(size: CGSize(width: 320, height: 200), flipped: false) { rect in
                NSGradient(colors: [.systemTeal, .systemIndigo])?.draw(in: rect, angle: 40)
                return true
            }
            clip.board.clearContents()
            clip.board.setData(NSBitmapImageRep(data: previewImg.tiffRepresentation!)!.representation(using: .png, properties: [:]), forType: .png)
            await clip.module.poll()
            clip.clock.now = realNow - 600
            clip.frontmost = "com.apple.Safari"
            await clip.copy("https://developer.apple.com/documentation/appkit/nspasteboard")
            clip.clock.now = realNow - 40
            clip.frontmost = "com.apple.Notes"
            await clip.copy("Move Tuesday standup to 3 PM. Review design, dev, and QA order before Monday evening.")
            clip.clock.now = realNow
            try await snap("clipboard", [clip.module])

            // 5. timer
            let (timer, stopTimer) = makeTimer(dir: root.appending(path: "timer"))
            try await snap("timer", [timer])
            stopTimer()

            // 6. calendar
            let calendar = makeCalendar()
            calendar.start()
            try await snap("calendar", [calendar])
            calendar.stop()

            // 7. tasks
            let tasks = makeTasks(dir: root.appending(path: "tasks"))
            try await waitUntil { !tasks.reminders.isEmpty }
            try await snap("tasks", [tasks])
            tasks.stop()

            // 8. system
            let system = makeSystem()
            system.start()
            let sampling = Task { await system.resources.run() }
            try await waitUntil { system.resources.history.count == ResourceMonitor.historyLength }
            try await snap("system", [system])
            sampling.cancel()
            system.stop()

            // 9. workspace & 10. launcher
            let wsDir = root.appending(path: "workspace")
            try FileManager.default.createDirectory(at: wsDir, withIntermediateDirectories: true)
            let scripts = ScriptLibrary(directory: wsDir)
            let scriptFile = wsDir.appending(path: "clean-build.sh")
            try "#!/bin/sh\necho 'Cleaned 248MB'\n".write(to: scriptFile, atomically: true, encoding: .utf8)
            try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: scriptFile.path)
            let apps = [
                ("com.apple.dt.Xcode", "Xcode"),
                ("com.apple.Safari", "Safari"),
                ("com.spotify.client", "Spotify"),
                ("com.apple.finder", "Finder"),
                ("com.apple.Terminal", "Terminal"),
                ("com.apple.calculator", "Calculator"),
                ("com.microsoft.VSCode", "Visual Studio Code"),
                ("md.obsidian", "Obsidian"),
            ].map { id, name in
                LauncherEntry(id: "app:\(id)", name: name, detail: "App", action: .open(OpenTarget(kind: .app, value: id, name: name)), aliases: [name])
            }
            let ws = WorkspaceModule(
                notices: NoticeCenter(), scripts: scripts, directory: wsDir, open: { _ in },
                windowClient: WindowClient(isTrusted: { true }, requestTrust: {}, frames: { _ in [CGRect(x: 0, y: 25, width: 900, height: 700)] }, place: { _, _ in .done }),
                screens: { [CGRect(x: 0, y: 25, width: 1512, height: 957)] }, placementWait: .milliseconds(50),
                scan: { apps })
            ws.start()
            let xcode = OpenTarget(kind: .app, value: "com.apple.dt.Xcode", name: "Xcode")
            let term = OpenTarget(kind: .app, value: "com.apple.Terminal", name: "Terminal")
            let obsidian = OpenTarget(kind: .app, value: "md.obsidian", name: "Obsidian")
            let proj = OpenTarget(kind: .path, value: "/Users/alex/Projects/MyNotch", name: "MyNotch")
            let docs = OpenTarget(kind: .url, value: "https://developer.apple.com/documentation/swiftui", name: "developer.apple.com")
            let repo = OpenTarget(kind: .url, value: "https://github.com/SUNGMYEONGGI/notchy", name: "github.com")
            _ = ws.save(WorkspaceProfile(name: "Development", targets: [xcode, term, proj, docs], placesWindows: true, windows: [
                AppWindows(bundleID: xcode.value, frames: [CGRect(x: 0, y: 25, width: 1000, height: 800)]),
                AppWindows(bundleID: term.value, frames: [CGRect(x: 1000, y: 25, width: 512, height: 800)]),
            ]))
            _ = ws.save(WorkspaceProfile(name: "Paper Writing", targets: [obsidian, docs, repo], placesWindows: true, windows: []))
            _ = ws.save(WorkspaceProfile(name: "Deep Focus", targets: [xcode, proj]))
            _ = ws.save(WorkspaceProfile(name: "Weekly Standup", targets: [docs, repo]))
            ws.add([proj, docs])
            try ws.scripts.register(RegisteredScript(name: "Clean DerivedData", path: scriptFile.path, timeout: 120))
            try await snap("workspace", [ws])

            ws.focusLauncher()
            ws.query = "spot"
            try await snap("launcher", [ws])
            ws.stop()

            // 11. developer
            let devDir = root.appending(path: "dev")
            let repos = ["notchy", "speech-dashboard", "thesis", "dotfiles", "clean"].map { "/Users/alex/Projects/\($0)" }
            try JSONStore<DeveloperModule.Saved>("developer", directory: devDir).save(.init(
                repositories: repos,
                folders: ["/Users/alex/Projects/notchy", "/Users/alex/Documents/Research", "/Users/alex/Downloads"],
                hosts: [SSHHost(address: "alex@gpu-03.lab.example.edu:2222", name: "Lab GPU"), SSHHost(address: "pi", name: ""), SSHHost(address: "root@10.0.0.4", name: "NAS")].compactMap { $0 }))
            var devSys = DeveloperSystem.fake
            devSys.repository = { path in
                if path.hasSuffix("clean") { return RepositoryStatus(porcelain: "# branch.oid (initial)\0# branch.head main\0") }
                var st = RepositoryStatus(porcelain: "# branch.oid 1\0# branch.head main\0# branch.upstream origin/main\0# branch.ab +2 -0\0")
                if !path.hasSuffix("dotfiles") { (st.staged, st.changed, st.untracked, st.conflicts) = (2, 5, 1, 0) }
                st.commits = zip([
                    "feat(core): add bilingual localization and app icon",
                    "fix(notch): preserve focus state on Esc",
                    "docs: rewrite README and Pages copy",
                    "refactor: simplify module registry",
                ], [600.0, 7200, 90_000, 300_000]).enumerated().map {
                    .init(hash: "40e9e2\($0.offset)", date: realNow.addingTimeInterval(-$0.element.1), subject: $0.element.0)
                }
                return st
            }
            devSys.ports = { DeveloperGallery.ports }
            devSys.docker = { .containers(context: "desktop-linux", DeveloperGallery.containers) }
            let dev = DeveloperModule(directory: devDir, defaults: MemoryDefaults(), system: devSys)
            dev.start()
            dev.part = .repositories
            try await snap("developer", [dev])
            dev.stop()

            // 12. research & 13. latex
            let resDir = root.appending(path: "research")
            try FileManager.default.createDirectory(at: resDir, withIntermediateDirectories: true)
            let fakeLatex = resDir.appending(path: "latexmk")
            try "#!/bin/sh\nsleep 15\n".write(to: fakeLatex, atomically: true, encoding: .utf8)
            try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: fakeLatex.path)
            let res = ResearchModule(
                notices: NoticeCenter(), directory: resDir, now: { self.fixedNow }, timeZone: { self.pacific },
                open: { _ in }, openURL: { _ in }, reveal: { _ in },
                texOutput: resDir.appending(path: "cache"), texTools: [fakeLatex.path], texTimeout: .seconds(30),
                chooseFiles: { _, _, _, _ in [] })
            res.start()
            let p1 = ResearchProject(
                name: "Low-Latency Speech Synthesis",
                deadlines: [
                    Deadline(title: "Paper submission (Interspeech 2027)", date: fixedNow.addingTimeInterval(4 * 86_400 + 3 * 3600), zone: Deadline.aoe),
                    Deadline(title: "Abstract registration", date: fixedNow.addingTimeInterval(-2 * 86_400), zone: "America/Los_Angeles"),
                    Deadline(title: "Camera-ready", date: fixedNow.addingTimeInterval(38 * 86_400), zone: "America/Los_Angeles"),
                ],
                links: [
                    OpenTarget(kind: .path, value: "/Users/alex/Research/tts/", name: "tts"),
                    OpenTarget(kind: .url, value: "zotero://select/library/collections/TTS", name: "Zotero Library"),
                    OpenTarget(kind: .url, value: "https://interspeech2027.org", name: "Conference Site"),
                ],
                memo: "4-bit quantization degrades prosody. Compare keeping the prosody predictor in fp16.")
            let p2 = ResearchProject(
                name: "Long-Context RAG Benchmark",
                deadlines: [Deadline(title: "Dataset release", date: fixedNow.addingTimeInterval(15 * 86_400), zone: "America/Los_Angeles")],
                memo: "Verify multi-document citation accuracy metrics.")
            let p3 = ResearchProject(name: "Thesis Chapter 3 Draft")
            res.saveProject(p1)
            res.saveProject(p2)
            res.saveProject(p3)
            res.selectProject(p1.id)
            res.part = .projects
            try await snap("research", [res])

            let mainTex = resDir.appending(path: "thesis_main.tex")
            let appendixTex = resDir.appending(path: "appendix.tex")
            try Data("\\documentclass{article}\n".utf8).write(to: mainTex)
            try Data("\\documentclass{article}\n".utf8).write(to: appendixTex)
            try Data("%PDF-1.4\n".utf8).write(to: resDir.appending(path: "thesis_main.pdf"))
            try Data("""
            (./thesis_main.tex (./chapters/experiment.tex
            ./chapters/experiment.tex:128: Missing $ inserted.
            ./chapters/experiment.tex:142: Environment align undefined.
            Package hyperref Warning: Token not allowed in a PDF string on input line 21.
            LaTeX Warning: Reference `tab:ablation' on input line 88 undefined.
            Overfull \\hbox (9.1pt too wide) in paragraph at lines 55--60
            Underfull \\vbox (badness 10000) has occurred while \\output is active at line 90
            ))
            """.utf8).write(to: resDir.appending(path: "thesis_main.log"))
            res.part = .latex
            await res.addTexFiles(from: [mainTex, appendixTex])
            res.selectedTexID = res.data.texFiles.first?.id
            res.dismissFeedback()
            try await snap("latex", [res])
            res.stop()

            // 14. usage
            let usage = UsageFixture()
            defer { usage.close() }
            let usageApps = ["com.apple.dt.Xcode": 1.0, "com.apple.Safari": 0.62, "com.apple.finder": 0.18, "com.apple.TextEdit": 0.09, "com.apple.Notes": 0.3, "com.apple.iCal": 0.05]
            let hours = [27: 2.0, 28: 5.5, 29: 4.0, 30: 6.0, 31: 3.0, 3: 1.2, 4: 5.4, 5: 3.3]
            for (d, h) in hours {
                let date = d > 20 ? CalendarDay(year: 2026, month: 12, day: d) : usage.day(d)
                let end = date.noon(in: usage.zone) + 8 * 3600
                for (app, share) in usageApps { usage.log.addUsage(app, seconds: h * 3600 * share / 2.24, endingAt: end) }
                usage.log.addFocus(seconds: h * 1700, endingAt: end)
                for _ in 0..<Int(h * 2) { usage.log.setTask(UUID(), completedAt: end) }
            }
            usage.module.period = .week
            try await snap("usage", [usage.module])

            // 15. life
            var lifeCal = Calendar(identifier: .gregorian)
            lifeCal.timeZone = pacific
            lifeCal.firstWeekday = 2
            let life = LifeModule(
                notices: NoticeCenter(), directory: root.appending(path: "life"), notificationCenters: [],
                now: { Date(timeIntervalSince1970: 1_798_167_600) }, calendar: { [lifeCal] in lifeCal },
                uptime: { 1000 }, playSound: { _ in })
            life.start()
            func lday(_ d: Int) -> CalendarDay { CalendarDay(year: 2026, month: 12, day: d) }
            for (name, target, days) in [
                ("Morning run 3 km", 3, [21, 23, 25, 14, 16, 18, 8, 10, 12]),
                ("Read 20 pages", 7, Array(12...24)),
                ("Leave phone in hallway at night", 5, [21, 22, 24]),
                ("Drink 2L water", 7, [21, 23, 24, 25]),
                ("Strength training", 2, [22]),
            ] {
                life.commitHabit(Habit(name: name, target: target, since: lday(1)))
                days.forEach { life.toggle(life.data.habits.last!, on: lday($0)) }
            }
            try await snap("life", [life])
            life.stop()

            // 16. automation
            let autoDir = root.appending(path: "automation")
            try FileManager.default.createDirectory(at: autoDir, withIntermediateDirectories: true)
            let autoScripts = ScriptLibrary(directory: autoDir)
            let backupSh = autoDir.appending(path: "backup.sh")
            let cleanupSh = autoDir.appending(path: "cleanup.sh")
            for f in [backupSh, cleanupSh] {
                try "#!/bin/sh\necho ok\n".write(to: f, atomically: true, encoding: .utf8)
                try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: f.path)
            }
            let sBackup = RegisteredScript(name: "Backup Docs", path: backupSh.path, timeout: 120)
            let sClean = RegisteredScript(name: "Clean Temp Cache", path: cleanupSh.path, timeout: 30, confirms: true)
            try autoScripts.register(sBackup)
            try autoScripts.register(sClean)
            let downloads = autoDir.appending(path: "Downloads", directoryHint: .isDirectory)
            try FileManager.default.createDirectory(at: downloads, withIntermediateDirectories: true)
            let auto = AutomationModule(
                notices: NoticeCenter(), scripts: autoScripts, directory: autoDir, defaults: MemoryDefaults(),
                sources: AutomationSources(observeAppActivation: { _ in {} }, observeDevice: { _ in {} }, watchFolder: { _, _ in {} }, scheduleTimer: { _, _ in {} }),
                open: { _ in }, now: { self.fixedNow },
                calendar: {
                    var c = Calendar(identifier: .gregorian)
                    c.timeZone = self.pacific
                    return c
                })
            auto.start()
            auto.saveRule(AutomationRule(name: "Morning kickoff alert", trigger: .schedule(hour: 9, minute: 0, weekdays: [2, 3, 4, 5, 6]), action: .notice(text: "Review today's calendar and priorities"), cooldownSeconds: 60))
            auto.saveRule(AutomationRule(name: "Backup arriving PDFs", trigger: .folderChanged(path: downloads.path, extensions: ["pdf", "zip"]), action: .runScript(scriptID: sBackup.id), cooldownSeconds: 300))
            auto.saveRule(AutomationRule(name: "Purge temp cache on AC power", trigger: .device(.powerConnected), action: .runScript(scriptID: sClean.id), cooldownSeconds: 600, requiresConfirmation: true))
            auto.saveRule(AutomationRule(name: "Open weekly doc after wake", isEnabled: false, trigger: .device(.didWake), action: .open(OpenTarget(kind: .url, value: "https://example.com/weekly", name: "example.com")), cooldownSeconds: 120, consecutiveFailures: 3))
            try await snap("automation", [auto])
            auto.stop()
    }

    @Test func renderNewModules() async throws {
        let previousLanguage = L10n.language
        L10n.language = .en
        defer { L10n.language = previousLanguage }
        let root = try makeTempDir("new")
        defer { try? FileManager.default.removeItem(at: root) }

        let camera = FakeCamera(), mic = FakeMic()
        camera.state.withLock { $0.cameras = [Camera(id: "a", name: "FaceTime HD Camera")] }
        mic.state.withLock {
            $0.devices["main"]?.isRunning = true
            $0.devices["main"]?.name = "MacBook Pro Microphone"
        }
        let mirror = MirrorModule(notices: NoticeCenter(), camera: camera.client, mic: mic.system, defaults: MemoryDefaults(), open: { _ in true })
        mirror.camera.startsOnOpen = true
        mirror.start()
        try await waitUntil { mirror.mic.isLoaded }
        try await snap("mirror", [mirror])
        mirror.stop()

        let sound = AudioState(devices: [
            AudioDevice(id: 1, name: "MacBook Pro Speakers", transport: kAudioDeviceTransportTypeBuiltIn, dataSource: nil),
            AudioDevice(id: 2, name: "AirPods Pro", transport: kAudioDeviceTransportTypeBluetooth, dataSource: nil),
            AudioDevice(id: 3, name: "Studio Display", transport: kAudioDeviceTransportTypeUSB, dataSource: nil),
        ], current: 2, volume: 0.62, isMuted: false)
        let audio = AudioModule(notices: NoticeCenter(), system: AudioSystem(read: { sound }, perform: { _ in noErr }, listen: { _, _, _ in {} }))
        audio.start()
        try await waitUntil { audio.audio.state != nil }
        try await snap("sound", [audio])
        audio.stop()

        let clock = TestClock()
        let notes = NotesModule(notices: NoticeCenter(), directory: root, now: { clock.now }, undoTime: .seconds(60))
        notes.start()
        for (days, text) in [
            (12.0, "Packing list\nPassport, charger, notebook"), (3, "Reading list\nThe Design of Everyday Things"),
            (0.1, "Weekly meeting\n\nOrder: design, engineering, operations.\nUpload slides to the shared folder by Monday evening.\n\nTo check\n- Room moved to Tuesday 3 PM\n- Visitor passes sent"),
        ] {
            clock.now = Date() - days * 86_400
            notes.create()
            notes.edit(try #require(notes.selection), text: text)
        }
        clock.now = Date()
        notes.togglePin(try #require(notes.notes.last).id)
        try await snap("notes", [notes])
        notes.stop()

        try await snapshot("drop", [], drop: true, folder: showcaseFolder, language: .en, dragTo: CGPoint(x: 560, y: 260), backdrop: nil)
    }
}
