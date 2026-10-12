import AppKit
import ConfigModel
import MagicTouchRuntime
import SwiftUI

/// The HUD toast (docs/07 §8): a borderless, non-activating panel that confirms a gesture.
@MainActor
final class HUDController {
    private var panel: NSPanel?
    private var hideTask: Task<Void, Never>?

    /// Shows `record` for 0.8 s on the screen with the cursor. A new event replaces the current one.
    func show(_ record: TriggerRecord, settings: HUDSettings) {
        let panel = panel ?? makePanel()
        self.panel = panel
        let view = HUDView(record: record, size: settings.size)
        let hosting = NSHostingView(rootView: view)
        hosting.frame.size = hosting.fittingSize
        panel.contentView = hosting
        panel.setContentSize(hosting.fittingSize)
        position(panel, settings: settings)
        panel.alphaValue = 0
        panel.orderFrontRegardless()
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.15
            panel.animator().alphaValue = 1
        }
        hideTask?.cancel()
        hideTask = Task { [weak self, weak panel] in
            try? await Task.sleep(for: .milliseconds(950))
            guard !Task.isCancelled, let panel else { return }
            NSAnimationContext.runAnimationGroup { context in
                context.duration = 0.25
                panel.animator().alphaValue = 0
            } completionHandler: {
                Task { @MainActor in
                    if self?.hideTask?.isCancelled == false || self?.hideTask == nil { panel.orderOut(nil) }
                }
            }
        }
    }

    private func makePanel() -> NSPanel {
        let panel = NSPanel(
            contentRect: NSRect(x: 0, y: 0, width: 300, height: 60), styleMask: [.nonactivatingPanel, .borderless],
            backing: .buffered, defer: true)
        panel.level = .statusBar
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        panel.ignoresMouseEvents = true
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        return panel
    }

    private func position(_ panel: NSPanel, settings: HUDSettings) {
        let mouse = NSEvent.mouseLocation
        let screen = NSScreen.screens.first { $0.frame.contains(mouse) } ?? NSScreen.main
        guard let frame = screen?.visibleFrame else { return }
        let size = panel.frame.size
        let origin: NSPoint =
            switch settings.position {
            case .bottom: NSPoint(x: frame.midX - size.width / 2, y: frame.minY + 80)
            case .top: NSPoint(x: frame.midX - size.width / 2, y: frame.maxY - size.height - 40)
            case .nearCursor: NSPoint(x: mouse.x + 16, y: mouse.y - size.height - 16)
            }
        panel.setFrameOrigin(origin)
    }
}

/// The HUD capsule: the rule's name and its trigger, with "(dry run)" when relevant.
struct HUDView: View {
    let record: TriggerRecord
    let size: HUDSettings.Size

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: record.ok || record.dryRun ? "hand.point.up.left.fill" : "exclamationmark.triangle.fill")
                .font(.system(size: iconSize))
            VStack(alignment: .leading, spacing: 2) {
                Text(record.ruleName + (record.dryRun ? " " + String(localized: "(dry run)") : ""))
                    .font(.headline)
                Text(record.trigger)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 10)
        .glassEffect(.regular, in: .capsule)
        .padding(8)
    }

    private var iconSize: CGFloat {
        switch size {
        case .small: 16
        case .regular: 20
        case .large: 26
        }
    }
}
