import AppKit
import ConfigModel
import RuleEditing
import SwiftUI

/// The Gesture Cheat Sheet (docs/07 §9.2 Help): every enabled rule as a glyph, its trigger chip
/// and its action, grouped by profile, with a small trackpad showing the rule's zone.
struct CheatSheetView: View {
    /// Shown as a sheet (with a Done button) rather than in its own window.
    var isSheet = false
    @Environment(EditorContext.self) private var context
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        let groups = context.snapshot.map { CheatSheet.groups($0.config, appName: AppNames.name) } ?? []
        VStack(spacing: 0) {
            ScrollView {
                CheatSheetContent(groups: groups, zones: context.zones, aspectRatio: context.padAspectRatio)
                    .padding(20)
            }
            .overlay {
                if groups.isEmpty {
                    ContentUnavailableView(
                        "No Gestures On", systemImage: "hand.raised.slash",
                        description: Text("Turn on a rule to see it here."))
                }
            }
            Divider()
            HStack {
                Button("Copy as Text") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(CheatSheet.text(groups), forType: .string)
                }
                Button("Print…") { printSheet(groups) }
                Spacer()
                if isSheet {
                    Button("Done") { dismiss() }.keyboardShortcut(.defaultAction)
                }
            }
            .padding(12)
        }
        .frame(minWidth: 560, minHeight: 420)
        .accessibilityIdentifier("cheatSheet")
    }

    /// Prints the sheet, rendered without its buttons.
    private func printSheet(_ groups: [CheatSheet.Group]) {
        let content = CheatSheetContent(groups: groups, zones: context.zones, aspectRatio: context.padAspectRatio)
            .padding(24)
            .frame(width: 560)
            .environment(\.colorScheme, .light)
        let hosting = NSHostingView(rootView: content)
        hosting.frame.size = hosting.fittingSize
        let info = NSPrintInfo.shared
        info.horizontalPagination = .fit
        info.verticalPagination = .automatic
        NSPrintOperation(view: hosting, printInfo: info).run()
    }
}

/// The groups and rows of the sheet.
struct CheatSheetContent: View {
    let groups: [CheatSheet.Group]
    let zones: [Zone]
    var aspectRatio: Double = PadShape.defaultAspectRatio

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            ForEach(groups) { group in
                VStack(alignment: .leading, spacing: 8) {
                    HStack(alignment: .firstTextBaseline) {
                        Text(group.name).font(.title2.weight(.semibold))
                        Text(group.scope).foregroundStyle(.secondary)
                        if !group.enabled {
                            Text("Off").font(.caption).padding(.horizontal, 6).background(.quaternary, in: .capsule)
                        }
                    }
                    .accessibilityAddTraits(.isHeader)
                    ForEach(group.rows) { row in
                        CheatSheetRow(row: row, zones: zones, aspectRatio: aspectRatio)
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// One rule: a mini trackpad with its zone, the gesture glyph and chip, and the action.
private struct CheatSheetRow: View {
    let row: CheatSheet.Row
    let zones: [Zone]
    let aspectRatio: Double

    var body: some View {
        HStack(spacing: 12) {
            TrackpadCanvas(
                zones: zones.filter { $0.id == row.zoneID }, selectedZoneID: row.zoneID, showsGrid: false,
                showsLabels: false, aspectRatio: aspectRatio
            )
            .frame(width: 64)
            .accessibilityHidden(true)
            Image(systemName: row.gestureSymbol)
                .font(.title3)
                .frame(width: 28)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(row.chip).font(.body.monospaced().weight(.medium))
                Text(row.trigger).font(.caption).foregroundStyle(.secondary)
            }
            .frame(minWidth: 180, alignment: .leading)
            Image(systemName: "arrow.right").foregroundStyle(.tertiary).accessibilityHidden(true)
            Label(row.action, systemImage: row.actionSymbol)
            Spacer()
            VStack(alignment: .trailing, spacing: 2) {
                Text(row.name).font(.callout).foregroundStyle(.secondary)
                if row.dryRun {
                    Text("dry run").font(.caption2).foregroundStyle(.orange)
                }
            }
        }
        .accessibilityElement(children: .combine)
    }
}

#Preview("Cheat sheet") {
    CheatSheetView()
        .environment(PreviewData.context())
        .frame(width: 720, height: 520)
}
