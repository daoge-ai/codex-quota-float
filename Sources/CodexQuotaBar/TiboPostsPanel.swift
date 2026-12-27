import AppKit
import CodexQuotaCore
import SwiftUI

struct TiboPostsPanel: View {
    @ObservedObject var monitor: TiboMonitor
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        if monitor.enabled {
            posts
        } else {
            VStack(alignment: .leading, spacing: 12) {
                Text("开启 Tibo 动态？").font(.headline)
                Text("每 10 分钟从 codex-reset.com 查询公开帖子。首次最多处理 15 条，之后只处理未分析的帖子。将通过本机 Codex CLI 在线翻译并判断重置信号，会消耗你的额度。")
                    .fixedSize(horizontal: false, vertical: true)
                HStack {
                    Button("暂不开启") { dismiss() }
                    Spacer()
                    Button("开启动态与翻译") { monitor.setEnabled(true) }
                }
            }
            .padding(16)
            .frame(width: 330)
            .background(Color(white: 90.0 / 255))
            .background(TiboPanelAppearance(onOutsideClick: { dismiss() }))
            .preferredColorScheme(.dark)
        }
    }

    private var posts: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                VStack(alignment: .leading, spacing: 3) {
                    Text("Tibo 动态").font(.headline)
                    Link("@thsottiaux · X 原账号", destination: URL(string: "https://x.com/thsottiaux")!)
                        .font(.caption)
                }
                Spacer()
                if monitor.isChecking { ProgressView().controlSize(.small).help("正在抓取或翻译新帖") }
                Button("立即检查") { Task { await monitor.check() } }.disabled(monitor.isChecking)
                Button("停用动态") { monitor.setEnabled(false); dismiss() }
                Button("关闭") { dismiss() }
            }
            VStack(alignment: .leading, spacing: 4) {
                if let stamp = monitor.state.lastCheckedAt {
                    Text("上次检查 \(stamp.formatted(date: .abbreviated, time: .shortened)) · 每 10 分钟检查")
                } else { Text("正在建立首次同步…") }
                if let stamp = monitor.state.sourceCheckedAt {
                    Text("来源采集时间 \(stamp.formatted(date: .abbreviated, time: .shortened))")
                }
                Text(monitor.notificationsEnabled ? "疑似重置另发系统通知" : "系统通知未开启；新帖仍会显示红色叹号")
            }
            .font(.caption).foregroundStyle(.secondary)
            if let error = monitor.error {
                Label(error, systemImage: "exclamationmark.triangle.fill")
                    .font(.callout).foregroundStyle(.orange).fixedSize(horizontal: false, vertical: true)
            }
            Divider()
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 18) {
                        if monitor.state.posts.isEmpty {
                            Text(monitor.isChecking ? "正在获取帖子，请稍候。" : "尚未获取帖子。请检查网络后重试。")
                                .foregroundStyle(.secondary)
                        }
                        ForEach(monitor.state.posts) { post in
                            VStack(alignment: .leading, spacing: 8) {
                                HStack {
                                    Text(post.publishedAt.formatted(date: .abbreviated, time: .shortened))
                                        .font(.caption).foregroundStyle(.secondary)
                                    Spacer()
                                    Link("查看原帖 ↗", destination: post.url).font(.caption)
                                }
                                if let analysis = post.analysis {
                                    Label(analysis.signal.label, systemImage: analysis.signal == .none ? "text.bubble" : "exclamationmark.circle.fill")
                                        .font(.callout.weight(.semibold))
                                        .foregroundStyle(analysis.signal == .none ? Color.secondary : .orange)
                                    Text("原文").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                                    Text(post.text).font(.system(size: 12)).textSelection(.enabled)
                                    Text("中文翻译").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                                    Text(analysis.chinese).font(.system(size: 14)).textSelection(.enabled)
                                    Text("判断依据：\(analysis.reason)")
                                        .font(.caption).foregroundStyle(.secondary).textSelection(.enabled)
                                } else {
                                    Text(post.text).font(.system(size: 12)).textSelection(.enabled)
                                    Text("中文翻译及语义判断待处理；失败时会在下次检查重试。")
                                        .font(.caption).foregroundStyle(.secondary)
                                }
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(12)
                            .background(.white.opacity(0.045), in: RoundedRectangle(cornerRadius: 10))
                        }
                    }
                    .id("tibo-posts-top")
                }
                .onAppear { proxy.scrollTo("tibo-posts-top", anchor: .top) }
            }
            Divider()
            VStack(alignment: .leading, spacing: 3) {
                Link("数据来源：codex-reset.com（公开 X 转录）", destination: URL(string: "https://codex-reset.com/")!)
                Text("转录可能延迟或遗漏；休眠、退出时不检查。语义判断不等于账户额度已重置。")
                Text("待处理帖子调用 Codex 翻译，消耗额度；原文与译文缓存在本机。")
            }
            .font(.caption2).foregroundStyle(.secondary)
        }
        .padding(16)
        .frame(width: 450, height: 530)
        .background(Color(white: 90.0 / 255))
        .background(TiboPanelAppearance(onOutsideClick: { dismiss() }))
        .preferredColorScheme(.dark)
        .environment(\.controlActiveState, .key)
    }
}

// A non-activating widget must not let popover materials follow another app's light appearance.
private struct TiboPanelAppearance: NSViewRepresentable {
    let onOutsideClick: () -> Void
    final class View: NSView {
        var onOutsideClick: (() -> Void)?
        private var localMonitor: Any?
        private var globalMonitor: Any?

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            stopWatching()
            startWatching()
            window?.appearance = NSAppearance(named: .darkAqua)
            if let root = window?.contentView?.superview { fixMaterial(root) }
        }

        func startWatching() {
            guard window != nil, localMonitor == nil else { return }
            let clicks: NSEvent.EventTypeMask = [.leftMouseDown, .rightMouseDown, .otherMouseDown]
            localMonitor = NSEvent.addLocalMonitorForEvents(matching: clicks) { [weak self] event in
                if let self, event.window !== self.window { self.closeFromOutsideClick() }
                return event
            }
            globalMonitor = NSEvent.addGlobalMonitorForEvents(matching: clicks) { [weak self] _ in
                self?.closeFromOutsideClick()
            }
        }

        private func closeFromOutsideClick() {
            let visible = window?.isVisible == true
            stopWatching()
            if visible { onOutsideClick?() }
        }

        func stopWatching() {
            if let localMonitor { NSEvent.removeMonitor(localMonitor) }
            if let globalMonitor { NSEvent.removeMonitor(globalMonitor) }
            localMonitor = nil
            globalMonitor = nil
        }

        private func fixMaterial(_ view: NSView) {
            if let material = view as? NSVisualEffectView {
                material.appearance = NSAppearance(named: .darkAqua)
                material.state = .active
            }
            view.subviews.forEach(fixMaterial)
        }
    }
    func makeNSView(context: Context) -> View {
        let view = View()
        view.onOutsideClick = onOutsideClick
        return view
    }
    func updateNSView(_ view: View, context: Context) {
        view.onOutsideClick = onOutsideClick
        view.startWatching()
    }
    static func dismantleNSView(_ view: View, coordinator: ()) { view.stopWatching() }
}
