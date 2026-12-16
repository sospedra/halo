import AppKit
import HaloKit
import QuickLookUI

/// The system Quick Look panel. A text item shows as a plain text file in a folder of its own.
/// QLPreviewPanel looks for its controller in the key window's responder chain, so `attach(to:)` puts this one there.
@MainActor public final class SystemQuickLookPanel: NSResponder, QuickLookPanel, @MainActor QLPreviewPanelDataSource {
    private let folder: URL
    private var current: URL?

    public init(folder: URL = FileManager.default.temporaryDirectory.appending(path: "Halo Quick Look")) {
        self.folder = folder
        super.init()
    }

    required init?(coder: NSCoder) { nil }

    /// Puts the panel's controller in the window's responder chain, after the window.
    public func attach(to window: NSWindow) {
        guard window.nextResponder !== self else { return }
        nextResponder = window.nextResponder
        window.nextResponder = self
    }

    public var isShown: Bool {
        QLPreviewPanel.sharedPreviewPanelExists() && QLPreviewPanel.shared().isVisible
    }

    public func show(_ item: QuickLookItem) {
        guard let url = file(for: item), let panel = QLPreviewPanel.shared() else { return }
        current = url
        guard panel.isVisible else { return panel.makeKeyAndOrderFront(nil) }
        panel.reloadData()
    }

    public func close() {
        guard isShown else { return }
        QLPreviewPanel.shared().orderOut(nil)
    }

    /// A file shows as it is. A text item is written to `<folder>/<title>.txt` first.
    func file(for item: QuickLookItem) -> URL? {
        switch item {
        case .file(let url): return url
        case .text(let title, let body): return write(body, titled: title)
        }
    }

    private func write(_ body: String, titled title: String) -> URL? {
        let name = title.map { "/:".contains($0) ? "-" : $0 }
        let url = folder.appending(path: String(name.isEmpty ? Array("Halo") : name) + ".txt")
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try Data(body.utf8).write(to: url, options: .atomic)
            return url
        } catch {
            return nil
        }
    }

    // MARK: - Panel control. AppKit calls these on the main thread.

    override public nonisolated func acceptsPreviewPanelControl(_ panel: QLPreviewPanel!) -> Bool { true }

    override public nonisolated func beginPreviewPanelControl(_ panel: QLPreviewPanel!) {
        MainActor.assumeIsolated {
            panel.dataSource = self
            panel.reloadData()
        }
    }

    override public nonisolated func endPreviewPanelControl(_ panel: QLPreviewPanel!) {
        MainActor.assumeIsolated { panel.dataSource = nil }
    }

    public func numberOfPreviewItems(in panel: QLPreviewPanel!) -> Int {
        current == nil ? 0 : 1
    }

    public func previewPanel(_ panel: QLPreviewPanel!, previewItemAt index: Int) -> (any QLPreviewItem)! {
        current.map { $0 as NSURL }
    }
}
