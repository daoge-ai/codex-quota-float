import AppKit
import CodexQuotaBarSupport
import CodexQuotaCore
import Foundation
import SwiftUI

private enum RuntimeDiagnostics {
    static var buildID: String {
        Bundle.main.object(forInfoDictionaryKey: "CodexQuotaBuildID") as? String ?? "development"
    }

    static var buildTimestamp: String {
        Bundle.main.object(forInfoDictionaryKey: "CodexQuotaBuildTimestamp") as? String ?? "local"
    }

    static var buildLine: String {
        "Build \(buildID) · \(buildTimestamp)"
    }

    static var executablePath: String {
        Bundle.main.executableURL?.path ?? CommandLine.arguments.first ?? "unknown"
    }
}

private enum StartupRefreshPolicy {
    static let initialRefreshDelay: Duration = .seconds(2)
    static let initialRefreshDelaySeconds: TimeInterval = 2
    static let unifiedRefreshIntervalSeconds: TimeInterval = 300
}

@MainActor
private final class RefreshCadence: ObservableObject {
    let intervalSeconds: TimeInterval
    @Published private(set) var nextRefreshAt: Date
    @Published private(set) var isRefreshing = false

    init(intervalSeconds: TimeInterval, initialDelaySeconds: TimeInterval) {
        self.intervalSeconds = intervalSeconds
        self.nextRefreshAt = Date().addingTimeInterval(initialDelaySeconds)
    }

    func markStarted(now: Date = Date()) {
        isRefreshing = true
        nextRefreshAt = now.addingTimeInterval(intervalSeconds)
    }

    func markFinished(now: Date = Date()) {
        isRefreshing = false
        nextRefreshAt = now.addingTimeInterval(intervalSeconds)
    }
}

private struct AppLaunchDiagnostics {
    let bundleIdentifier: String
    let executablePath: String
    let signingIdentity: String
    let isAdHocSigned: Bool

    static func capture() -> AppLaunchDiagnostics {
        let bundlePath = Bundle.main.bundleURL.path
        let signingReport = signingReport(for: bundlePath)
        let bundleIdentifier = Bundle.main.bundleIdentifier ?? "unknown"
        let executablePath = RuntimeDiagnostics.executablePath
        let identity = parseSigningIdentity(from: signingReport) ?? "unknown"
        let isAdHoc = signingReport.contains("Signature=adhoc")

        return AppLaunchDiagnostics(
            bundleIdentifier: bundleIdentifier,
            executablePath: executablePath,
            signingIdentity: identity,
            isAdHocSigned: isAdHoc
        )
    }

    private static func signingReport(for path: String) -> String {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/codesign")
        process.arguments = ["-dv", "--verbose=4", path]
        let outputPipe = Pipe()
        process.standardError = outputPipe
        process.standardOutput = Pipe()

        do {
            try process.run()
            process.waitUntilExit()
        } catch {
            return "codesign_unavailable:\(error.localizedDescription)"
        }

        let data = outputPipe.fileHandleForReading.readDataToEndOfFile()
        return String(data: data, encoding: .utf8) ?? ""
    }

    private static func parseSigningIdentity(from report: String) -> String? {
        let lines = report.split(separator: "\n").map(String.init)
        if let authority = lines.first(where: { $0.hasPrefix("Authority=") }) {
            return String(authority.dropFirst("Authority=".count))
        }
        if lines.contains(where: { $0 == "Signature=adhoc" }) {
            return "adhoc"
        }
        return nil
    }
}

private struct StartupImportDecision {
    let shouldImport: Bool
    let reason: String
}

private final class FullBleedHostingView<Content: View>: NSHostingView<Content> {
    override var safeAreaInsets: NSEdgeInsets {
        NSEdgeInsets()
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate {
    private var manager: QuotaManager!
    private var secretStore: KeychainSecretStore!
    private var profileStore: FileProfileStore!
    private var desktopWidgetWindow: NSPanel?
    private let tiboMonitor = TiboMonitor()
    private var didPerformStartupImport = false
    private var startupImportReason = "not_evaluated"
    private var unifiedPollingTask: Task<Void, Never>?
    private var isRunningUnifiedRefresh = false
    private let keychainSecurityACLVersion = 3
    private let keychainSecurityACLVersionKey = "keychainSecurityACLVersion"
    private let refreshCadence = RefreshCadence(
        intervalSeconds: StartupRefreshPolicy.unifiedRefreshIntervalSeconds,
        initialDelaySeconds: StartupRefreshPolicy.initialRefreshDelaySeconds
    )
    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)
        let launchDiagnostics = AppLaunchDiagnostics.capture()
        NSLog(
            "CodexQuotaBar launching build=%@ bundleID=%@ path=%@ signingIdentity=%@ adhoc=%@",
            RuntimeDiagnostics.buildID,
            launchDiagnostics.bundleIdentifier,
            launchDiagnostics.executablePath,
            launchDiagnostics.signingIdentity,
            String(launchDiagnostics.isAdHocSigned)
        )

        secretStore = KeychainSecretStore()
        profileStore = FileProfileStore()
        manager = QuotaManager(
            store: FileSlotStore(),
            provider: OfficialCodexProvider(secretStore: secretStore),
            importer: CodexAuthImporter(secretStore: secretStore, profileStore: profileStore)
        )
        manager.load()
        migrateStoredProfiles()
        let startupImportDecision = evaluateStartupImport()
        startupImportReason = startupImportDecision.reason
        if startupImportDecision.shouldImport {
            didPerformStartupImport = true
            if silentlyImportCurrentCodexAccount() {
                UserDefaults.standard.set(keychainSecurityACLVersion, forKey: keychainSecurityACLVersionKey)
            }
        }
        NSLog(
            "CodexQuotaBar startup import performed=%@ reason=%@",
            String(didPerformStartupImport),
            startupImportReason
        )

        NSWorkspace.shared.notificationCenter.addObserver(
            self, selector: #selector(updateForegroundVisibility),
            name: NSWorkspace.didActivateApplicationNotification, object: nil
        )
        updateForegroundVisibility()
        if tiboMonitor.enabled { tiboMonitor.start() }
        Task { @MainActor in
            try? await Task.sleep(for: StartupRefreshPolicy.initialRefreshDelay)
            await refreshEverything(quotaTrigger: .launch)
            startUnifiedPolling()
        }
    }

    @objc private func updateForegroundVisibility() {
        guard let active = NSWorkspace.shared.frontmostApplication else { return }
        // Keep the widget available while interacting with its own news popover.
        if active.processIdentifier == ProcessInfo.processInfo.processIdentifier { return }
        let name = active.bundleURL?.lastPathComponent
        if name == "Codex.app" || name == "ChatGPT.app" {
            showDesktopWidget()
        } else {
            NotificationCenter.default.post(name: Notification.Name("CodexQuotaBarHidePosts"), object: nil)
            desktopWidgetWindow?.orderOut(nil)
        }
    }

    private func showDesktopWidget() {
        if desktopWidgetWindow == nil {
            let cornerRadius: CGFloat = 6
            let initialFrame = DesktopWidgetFrameStore.initialFrame(visibleFrame: desktopWidgetVisibleFrame())
            let panel = NSPanel(
                contentRect: initialFrame,
                styleMask: [.borderless, .resizable, .nonactivatingPanel],
                backing: .buffered,
                defer: false
            )
            panel.minSize = DesktopWidgetFrameStore.minimumSize
            panel.contentAspectRatio = NSSize(width: 1, height: 1)
            panel.delegate = self
            panel.title = ""
            panel.titleVisibility = .hidden
            panel.titlebarAppearsTransparent = true
            panel.isOpaque = false
            panel.backgroundColor = .clear
            panel.hasShadow = false
            panel.level = .floating
            panel.collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary]
            panel.isMovableByWindowBackground = true
            let hostingView = FullBleedHostingView(rootView: FloatingDesktopWidgetView(
                manager: manager,
                tiboMonitor: tiboMonitor
            ))
            hostingView.wantsLayer = true
            hostingView.layer?.cornerRadius = cornerRadius
            hostingView.layer?.maskedCorners = [.layerMinXMinYCorner, .layerMaxXMinYCorner, .layerMinXMaxYCorner, .layerMaxXMaxYCorner]
            hostingView.layer?.masksToBounds = true
            hostingView.layer?.backgroundColor = NSColor.clear.cgColor
            panel.contentView = hostingView
            hideDesktopWidgetWindowChrome(panel)
            desktopWidgetWindow = panel
        }

        if let window = desktopWidgetWindow {
            let frame = DesktopWidgetFrameStore.clampedFrame(window.frame, visibleFrame: desktopWidgetVisibleFrame())
            window.setFrame(frame, display: false)
            saveDesktopWidgetFrame(window)
        }
        desktopWidgetWindow?.orderFrontRegardless()
        UserDefaults.standard.set(true, forKey: "desktopWidgetVisible")
    }

    func windowDidMove(_ notification: Notification) {
        saveDesktopWidgetFrame(from: notification)
    }

    func windowDidResize(_ notification: Notification) {
        guard let window = notification.object as? NSWindow, window === desktopWidgetWindow else { return }
        guard !window.inLiveResize else { return }

        saveDesktopWidgetFrame(window)
    }

    func windowDidEndLiveResize(_ notification: Notification) {
        saveDesktopWidgetFrame(from: notification)
    }

    private func hideDesktopWidgetWindowChrome(_ window: NSWindow) {
        [
            NSWindow.ButtonType.closeButton,
            .miniaturizeButton,
            .zoomButton,
            .toolbarButton,
            .documentIconButton
        ].forEach { buttonType in
            window.standardWindowButton(buttonType)?.isHidden = true
        }

        guard let titlebarView = window.standardWindowButton(.closeButton)?.superview else { return }
        titlebarView.isHidden = true
        if let titlebarContainer = titlebarView.superview,
           String(describing: type(of: titlebarContainer)).localizedCaseInsensitiveContains("titlebar") {
            titlebarContainer.isHidden = true
        }
    }

    private func saveDesktopWidgetFrame(from notification: Notification) {
        guard let window = notification.object as? NSWindow, window === desktopWidgetWindow else { return }
        saveDesktopWidgetFrame(window)
    }

    private func saveDesktopWidgetFrame(_ window: NSWindow) {
        DesktopWidgetFrameStore.save(window.frame)
    }

    private func desktopWidgetVisibleFrame() -> CGRect {
        if let window = desktopWidgetWindow,
           let screen = NSScreen.screens.first(where: { $0.visibleFrame.intersects(window.frame) }) {
            return screen.visibleFrame
        }

        return NSScreen.main?.visibleFrame
            ?? NSScreen.screens.first?.visibleFrame
            ?? CGRect(x: 0, y: 0, width: 1440, height: 900)
    }

    @discardableResult
    private func silentlyImportCurrentCodexAccount() -> Bool {
        manager.importCurrentCodexAccount()
        manager.load()
        return manager.lastError == nil
    }

    private func evaluateStartupImport() -> StartupImportDecision {
        manager.load()
        let activeSlots = manager.slots.filter(\.isActive)
        let activeSlotIDs = Set(activeSlots.map(\.slotID))
        let currentProfiles = ((try? profileStore.load().profiles) ?? [])
            .filter { $0.isCurrentSystemAccount && activeSlotIDs.contains($0.slotID) }

        if activeSlots.isEmpty {
            do {
                return try manager.importer.currentCredentialFingerprint() == nil
                    ? StartupImportDecision(shouldImport: false, reason: "no_active_slots_no_auth_file")
                    : StartupImportDecision(shouldImport: true, reason: "no_active_slots")
            } catch {
                return StartupImportDecision(shouldImport: false, reason: "auth_fingerprint_unavailable")
            }
        }

        do {
            guard let currentFingerprint = try manager.importer.currentCredentialFingerprint() else {
                return currentProfiles.isEmpty
                    ? StartupImportDecision(shouldImport: false, reason: "active_slots_but_no_auth_file")
                    : StartupImportDecision(shouldImport: false, reason: "active_slots_using_cached_profile_metadata")
            }

            if currentProfiles.contains(where: { $0.credentialFingerprint == currentFingerprint }) {
                if UserDefaults.standard.integer(forKey: keychainSecurityACLVersionKey) < keychainSecurityACLVersion {
                    return StartupImportDecision(shouldImport: true, reason: "keychain_security_acl_refresh")
                }
                return StartupImportDecision(shouldImport: false, reason: "profile_fingerprint_matches_auth")
            }

            return StartupImportDecision(
                shouldImport: true,
                reason: currentProfiles.isEmpty ? "missing_profile_metadata" : "auth_fingerprint_changed"
            )
        } catch {
            NSLog("CodexQuotaBar startup import check failed: %@", error.localizedDescription)
            return StartupImportDecision(shouldImport: false, reason: "auth_fingerprint_check_failed")
        }
    }

    private func startUnifiedPolling() {
        guard unifiedPollingTask == nil else { return }
        unifiedPollingTask = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                let secondsUntilRefresh = max(0, self?.refreshCadence.nextRefreshAt.timeIntervalSinceNow ?? 0)
                if secondsUntilRefresh > 0 {
                    let sleepSeconds = secondsUntilRefresh
                    try? await Task.sleep(nanoseconds: UInt64(sleepSeconds * 1_000_000_000))
                    continue
                }
                if Task.isCancelled { break }
                await self?.refreshEverything(quotaTrigger: .polling)
            }
        }
    }

    private func refreshEverything(quotaTrigger: QuotaRefreshTrigger) async {
        guard !isRunningUnifiedRefresh else { return }
        isRunningUnifiedRefresh = true
        refreshCadence.markStarted()
        defer {
            isRunningUnifiedRefresh = false
            refreshCadence.markFinished()
        }
        await manager.refreshAll(trigger: quotaTrigger)
    }

    private func migrateStoredProfiles() {
        do {
            _ = try profileStore.load()
        } catch {
            NSLog("CodexQuotaBar profile migration failed: \(error.localizedDescription)")
        }
    }
}

private struct FloatingDesktopWidgetView: View {
    @ObservedObject var manager: QuotaManager
    @ObservedObject var tiboMonitor: TiboMonitor
    @State private var showingTiboPosts = false

    var body: some View {
        VStack(spacing: 0) {
            if !manager.slots.contains(where: { $0.isActive }) {
                Text("请登录 Codex\n重启悬浮窗")
                    .font(.system(size: 9, weight: .medium))
                    .multilineTextAlignment(.center)
                    .foregroundStyle(.white)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(Color(white: 0.055), in: RoundedRectangle(cornerRadius: 6))
                    .help("请先使用 ChatGPT 账号登录 Codex，确认 ~/.codex/auth.json 可用。")
            }
            ForEach(manager.slots.filter(\.isActive)) { slot in
                VStack(alignment: .leading, spacing: 0) {
                    HStack(spacing: 1) {
                        Text("Codex")
                            .font(.custom("Avenir Next Demi Bold", size: 14 * 2 / 3))
                            .foregroundStyle(.white.opacity(0.94))
                            .lineLimit(1)
                        Spacer(minLength: 0)
                        FloatingRefreshButton(
                            isRefreshing: manager.refreshingSlotIDs.contains(slot.slotID),
                            action: { Task { await manager.refreshSlot(slot.slotID) } }
                        )
                        Button {
                            tiboMonitor.markRead()
                            showingTiboPosts = true
                        } label: {
                            Image(systemName: tiboMonitor.unreadCount > 0 ? "exclamationmark.circle.fill" : (tiboMonitor.error == nil ? "bell" : "exclamationmark.triangle.fill"))
                                .font(.system(size: 10, weight: .bold))
                                .foregroundStyle(tiboMonitor.unreadCount > 0 ? .red : (tiboMonitor.error == nil ? .white.opacity(0.55) : .orange))
                                .frame(width: 12, height: 12)
                        }
                        .buttonStyle(.borderless)
                        .help(tiboMonitor.unreadCount > 0 ? "Tibo 有 \(tiboMonitor.unreadCount) 条未读帖子" : "查看 Tibo 动态与监控状态")
                        .accessibilityLabel("查看 Tibo 动态")
                        .popover(isPresented: $showingTiboPosts, arrowEdge: .top) {
                            TiboPostsPanel(monitor: tiboMonitor)
                        }
                    }
                    .frame(height: 10)
                    Spacer(minLength: 0)
                    if let window = slot.lastSnapshot?.quotaWindows.first {
                        VStack(spacing: 2) {
                            FloatingProgressBar(value: window.remainingPercent, color: quotaColor(window.remainingPercent), height: 3)
                                .padding(.vertical, 0.5)
                            Text(QuotaFormatters.absoluteResetText(window.resetAt))
                                .font(.system(size: 8, weight: .medium))
                                .foregroundStyle(Color(red: 1, green: 0.9, blue: 0))
                                .lineLimit(1)
                                .minimumScaleFactor(0.85)
                                .frame(height: 10)
                        }
                        .frame(maxWidth: .infinity)
                    } else {
                        Text("暂无数据").font(.system(size: 6)).foregroundStyle(.white.opacity(0.32))
                    }
                }
                .padding(3)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                .background(Color(white: 0.055), in: RoundedRectangle(cornerRadius: 6))
                .overlay {
                    if let window = slot.lastSnapshot?.quotaWindows.first {
                        Text("\(window.remainingPercent)%")
                            .font(.system(size: 24, weight: .heavy))
                            .monospacedDigit()
                            .lineLimit(1)
                            .minimumScaleFactor(0.7)
                            .foregroundStyle(quotaColor(window.remainingPercent))
                            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .center)
                            .allowsHitTesting(false)
                    }
                }
                .overlay(RoundedRectangle(cornerRadius: 6).stroke(Color(red: 0, green: 0.82, blue: 0.95).opacity(0.5), lineWidth: 1))
            }
        }
        .frame(minWidth: DesktopWidgetFrameStore.minimumSize.width, minHeight: DesktopWidgetFrameStore.minimumSize.height)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .preferredColorScheme(.dark)
        .onReceive(NotificationCenter.default.publisher(for: Notification.Name("CodexQuotaBarHidePosts"))) { _ in
            showingTiboPosts = false
        }
        .contextMenu {
            Button("退出") { NSApp.terminate(nil) }
        }
    }
}

private struct FloatingRefreshButton: View {
    let isRefreshing: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: "arrow.clockwise")
                .font(.system(size: 8.5 * 2 / 3, weight: .bold))
                .foregroundStyle(.white.opacity(isRefreshing ? 0.24 : 0.62))
                .frame(width: 11, height: 10)
                .background(Color.white.opacity(0.055), in: RoundedRectangle(cornerRadius: 2.5))
                .overlay(RoundedRectangle(cornerRadius: 2.5).stroke(Color.white.opacity(0.06), lineWidth: 0.7))
        }
        .buttonStyle(.borderless)
        .disabled(isRefreshing)
        .help("刷新")
    }
}

private func quotaColor(_ value: Int?) -> Color {
    guard let value else { return .white.opacity(0.46) }
    if value <= 20 { return Color(red: 0.85, green: 0.28, blue: 0.28) }
    if value <= 50 { return Color(red: 0.90, green: 0.65, blue: 0.20) }
    return Color(red: 0.15, green: 0.85, blue: 0.45)
}

private struct FloatingProgressBar: View {
    let value: Int?
    let color: Color
    let height: CGFloat

    var body: some View {
        GeometryReader { proxy in
            ZStack(alignment: .leading) {
                RoundedRectangle(cornerRadius: height / 2)
                    .fill(.white.opacity(0.07))
                RoundedRectangle(cornerRadius: height / 2)
                    .fill(LinearGradient(
                        colors: [color.opacity(0.75), color],
                        startPoint: .leading, endPoint: .trailing
                    ))
                    .frame(width: proxy.size.width * CGFloat(clampedValue) / 100)
                    .animation(.spring(response: 0.5, dampingFraction: 0.75), value: clampedValue)
            }
        }
        .frame(height: height)
    }

    private var clampedValue: Int {
        max(0, min(100, value ?? 0))
    }
}


let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.run()
