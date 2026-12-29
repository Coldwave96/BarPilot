//
//  TouchBarPreviewView.swift
//  BarPilot
//
//  SwiftUI shell for the live Touch Bar preview: header controls, stage bridge, and footer bar.
//  Hover, drag, Option-key, and layout metrics live in isolated observable models so frequent
//  pointer events only re-render the leaf header/footer bars instead of re-invoking the stage bridge.
//

import AppKit
import SwiftUI

extension PreviewControlStrip {
    /// Localized segment title ("Current" / "Collapsed" / "Expanded").
    var title: String { L10n.preview(rawValue) }
}

struct PreviewStageMetrics: Equatable {
    let usage: PreviewSpaceUsage
    let draftCount: Int
    let hiddenCount: Int
    let connectedLive: Bool
}

struct PreviewItemSummary: Equatable {
    let id: UUID
    let title: String
    let align: PresetAlign
    let width: CGFloat
    let isFixedWidth: Bool
    let status: PreviewItemStatus
    let isGroup: Bool
}

struct PreviewDragFeedback: Equatable {
    let title: String
    let targetAlign: PresetAlign
    let isNoOp: Bool
    let constrainedToFixedAlign: Bool
}

private final class PreviewHeaderModel: ObservableObject {
    @Published var metrics: PreviewStageMetrics?
}

private final class PreviewFooterModel: ObservableObject {
    @Published var hoveredSummary: PreviewItemSummary?
    @Published var selectedSummary: PreviewItemSummary?
    @Published var dragFeedback: PreviewDragFeedback?
    @Published var optionKeyHeld = false
}

/// Non-observable container held in `@State` so `TouchBarPreviewView.body` does not subscribe to
/// high-frequency hover/drag/metrics publications.
private final class PreviewLiveModels {
    let header = PreviewHeaderModel()
    let footer = PreviewFooterModel()
}

struct TouchBarPreviewView: View {
    @ObservedObject var document: PresetDocument
    @ObservedObject var state: CustomizerState
    let runtime: RunningTouchBar
    var onSave: (() -> Void)? = nil

    @State private var controlStrip = PreviewControlStrip.current
    @State private var models = PreviewLiveModels()

    @AppStorage("com.coldwave96.BarPilot.preview.showZones") private var showZones = true
    @AppStorage("com.coldwave96.BarPilot.preview.showHiddenItems") private var showHiddenItems = false
    @AppStorage("com.coldwave96.BarPilot.preview.zoomScale") private var zoomRaw = PreviewZoom.fit.rawValue

    private var zoom: PreviewZoom {
        get { PreviewZoom(rawValue: zoomRaw) ?? .fit }
        nonmutating set { zoomRaw = newValue.rawValue }
    }

    private var stageHeight: CGFloat {
        let scale = zoom.stageScale
        let barHeight = TouchBarMetrics.height * scale
        let verticalPadding: CGFloat = 22 * scale + 6
        let zonesExtra: CGFloat = (showZones && controlStrip != .expanded) ? 24 * scale : 0
        return ceil(barHeight + verticalPadding + zonesExtra)
    }

    var body: some View {
        VStack(spacing: 0) {
            PreviewHeaderBar(
                document: document,
                state: state,
                headerModel: models.header,
                controlStrip: $controlStrip,
                showZones: $showZones,
                showHiddenItems: $showHiddenItems,
                zoom: Binding(get: { zoom }, set: { zoom = $0 }),
                onSave: onSave
            )
            .frame(height: 26)
            .padding(.horizontal, 14)
            .padding(.vertical, 8)

            Rectangle()
                .fill(TerminalTheme.border)
                .frame(height: 1)

            ZStack {
                LinearGradient(
                    colors: [
                        Color(NSColor(calibratedWhite: 0.125, alpha: 1)),
                        Color(NSColor(calibratedWhite: 0.085, alpha: 1)),
                    ],
                    startPoint: .top,
                    endPoint: .bottom
                )
                PreviewStripBridge(
                    document: document,
                    state: state,
                    runtime: runtime,
                    controlStrip: controlStrip,
                    zoom: zoom,
                    showZones: showZones,
                    showHiddenItems: showHiddenItems,
                    models: models
                )
            }
            .frame(maxWidth: .infinity)
            .frame(height: stageHeight)
            .clipped()

            Rectangle()
                .fill(TerminalTheme.border)
                .frame(height: 1)

            PreviewFooterBar(
                document: document,
                state: state,
                footerModel: models.footer
            )
            .frame(height: 22)
            .padding(.horizontal, 14)
            .padding(.vertical, 7)
        }
        .background(TerminalTheme.surface)
        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .stroke(TerminalTheme.border, lineWidth: 1)
        )
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Touch Bar preview")
    }
}

// MARK: - Header Bar

private struct PreviewHeaderBar: View {
    @ObservedObject var document: PresetDocument
    @ObservedObject var state: CustomizerState
    @ObservedObject var headerModel: PreviewHeaderModel
    @Binding var controlStrip: PreviewControlStrip
    @Binding var showZones: Bool
    @Binding var showHiddenItems: Bool
    @Binding var zoom: PreviewZoom
    let onSave: (() -> Void)?

    var body: some View {
        HStack(spacing: 10) {
            breadcrumbAndStatus
            Spacer(minLength: 8)
            if let metrics = headerModel.metrics {
                spaceUsageMeter(metrics.usage)
            }
            viewOptionToggles
            zoomMenu
            Picker(L10n.preview("Control Strip"), selection: $controlStrip) {
                ForEach(PreviewControlStrip.allCases, id: \.self) { Text($0.title).tag($0) }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .controlSize(.regular)
            .fixedSize()
            .help(L10n.preview("Compare the current Touch Bar with a collapsed or expanded system Control Strip"))
        }
    }

    private var breadcrumbAndStatus: some View {
        HStack(spacing: 8) {
            if state.groupPath.isEmpty {
                statusPill
            } else {
                HStack(spacing: 4) {
                    Button {
                        state.backToMain()
                    } label: {
                        HStack(spacing: 3) {
                            Image(systemName: "chevron.left")
                                .font(.system(size: 11, weight: .semibold))
                            Text(L10n.preview("Main Bar"))
                        }
                    }
                    .buttonStyle(.borderless)
                    .font(.system(size: 12.5, weight: .medium, design: .monospaced))
                    .foregroundColor(TerminalTheme.green)
                    .help(L10n.preview("Return to the main Touch Bar"))

                    ForEach(Array(state.groupPath.enumerated()), id: \.element) { index, groupID in
                        if let group = document.item(withID: groupID) {
                            Image(systemName: "chevron.right")
                                .font(.system(size: 10, weight: .semibold))
                                .foregroundColor(.secondary)
                                .accessibilityHidden(true)
                            if index == state.groupPath.count - 1 {
                                Text(verbatim: group.listTitle)
                                    .font(.system(size: 12.5, weight: .semibold))
                                    .lineLimit(1)
                            } else {
                                Button {
                                    state.enterGroup(groupID, in: document)
                                } label: {
                                    Text(verbatim: group.listTitle)
                                        .font(.system(size: 12.5))
                                        .lineLimit(1)
                                }
                                .buttonStyle(.borderless)
                                .foregroundColor(.secondary)
                            }
                        }
                    }
                }
                statusPill
            }

            if document.isDirty, let onSave {
                Button(action: onSave) {
                    Text(L10n.preview("Apply (⌘S)"))
                        .font(.system(size: 12, weight: .medium))
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
                .help(L10n.preview("Save and apply to the Touch Bar (⌘S)"))
            }
        }
    }

    @ViewBuilder
    private var statusPill: some View {
        if document.isDirty {
            let count = headerModel.metrics?.draftCount ?? 0
            let label = count > 0
                ? String(format: L10n.preview("Unsaved (%ld)"), count)
                : L10n.preview("Unsaved draft")
            pillBadge(text: label, dotColor: .orange, tint: .orange)
                .help(L10n.preview("Items with an orange dot are draft previews until saved"))
        } else if headerModel.metrics?.connectedLive == true {
            pillBadge(text: L10n.preview("Live"), dotColor: .green, tint: .green)
                .help(L10n.preview("Mirrored live from your active Touch Bar"))
        } else {
            pillBadge(text: L10n.preview("Simulated"), dotColor: .secondary, tint: .secondary)
                .help(L10n.preview("Touch Bar is not currently mounted; showing simulated layout"))
        }
    }

    private func pillBadge(text: String, dotColor: Color, tint: Color) -> some View {
        HStack(spacing: 6) {
            Circle()
                .fill(dotColor)
                .frame(width: 7, height: 7)
            Text(verbatim: text)
                .font(.system(size: 12, weight: .medium))
                .lineLimit(1)
        }
        .foregroundColor(tint == .secondary ? .secondary : tint)
        .padding(.horizontal, 9)
        .padding(.vertical, 3.5)
        .background(tint.opacity(0.13))
        .clipShape(Capsule())
    }

    private func spaceUsageMeter(_ usage: PreviewSpaceUsage) -> some View {
        let barColor: Color = {
            switch usage.level {
            case .normal: return TerminalTheme.green
            case .tight: return TerminalTheme.amber
            case .overflow: return TerminalTheme.red
            }
        }()
        let text: String = usage.isExpandedControlStrip
            ? L10n.preview("0 pt (covered)")
            : String(format: L10n.preview("%g / %g pt"),
                     usage.usedWidth, usage.availableWidth)
        let helpText: String = {
            if usage.isExpandedControlStrip {
                return L10n.preview("Expanded Control Strip covers the entire BarPilot area")
            }
            let source = usage.measured
                ? L10n.preview("Application width measured on this Touch Bar")
                : L10n.preview("Reference width for the simulated layout")
            if usage.level == .overflow {
                return source + " · " + L10n.preview("Overflowing zones scroll horizontally")
            }
            return source
        }()

        return HStack(spacing: 7) {
            Text(verbatim: text)
                .font(.system(size: 12, weight: .medium).monospacedDigit())
                .foregroundColor(usage.level == .overflow ? .red : .secondary)
                .lineLimit(1)
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule().fill(Color.secondary.opacity(0.22))
                    Capsule()
                        .fill(barColor)
                        .frame(width: max(0, geo.size.width * CGFloat(usage.fillRatio)))
                }
            }
            .frame(width: 44, height: 6)
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 4)
        .background(TerminalTheme.inputSurface)
        .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .stroke(TerminalTheme.border, lineWidth: 0.75)
        )
        .help(helpText)
    }

    private var viewOptionToggles: some View {
        HStack(spacing: 5) {
            Button {
                showZones.toggle()
            } label: {
                Image(systemName: "rectangle.split.3x1")
                    .font(.system(size: 12.5, weight: .medium))
                    .foregroundColor(showZones ? TerminalTheme.green : TerminalTheme.textSecondary)
                    .frame(width: 28, height: 24)
                    .background(showZones ? TerminalTheme.green.opacity(0.14) : Color.clear)
                    .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
            }
            .buttonStyle(.plain)
            .overlay(
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .stroke(showZones ? TerminalTheme.green.opacity(0.5) : TerminalTheme.border, lineWidth: 0.75)
            )
            .help(L10n.preview("Show Left / Center / Right zone guides"))
            .accessibilityLabel(L10n.preview("Toggle zone guides"))

            let hiddenCount = headerModel.metrics?.hiddenCount ?? 0
            Button {
                showHiddenItems.toggle()
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: showHiddenItems ? "eye" : "eye.slash")
                        .font(.system(size: 12.5, weight: .medium))
                    if hiddenCount > 0 {
                        Text("\(hiddenCount)")
                            .font(.system(size: 11, weight: .semibold).monospacedDigit())
                    }
                }
                .foregroundColor(showHiddenItems ? TerminalTheme.green : TerminalTheme.textSecondary)
                .padding(.horizontal, hiddenCount > 0 ? 7 : 6)
                .frame(height: 24)
                .background(showHiddenItems ? TerminalTheme.green.opacity(0.14) : Color.clear)
                .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
            }
            .buttonStyle(.plain)
            .overlay(
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .stroke(showHiddenItems ? TerminalTheme.green.opacity(0.5) : TerminalTheme.border, lineWidth: 0.75)
            )
            .help(hiddenCount > 0
                  ? String(format: L10n.preview("Show %ld hidden or app-specific items as ghosts"), hiddenCount)
                  : L10n.preview("Show hidden or app-specific items as ghosts"))
            .accessibilityLabel(L10n.preview("Toggle hidden items"))
        }
    }

    private var zoomMenu: some View {
        Menu {
            ForEach(PreviewZoom.allCases) { option in
                Button {
                    zoom = option
                } label: {
                    if option == zoom {
                        Label(option.title, systemImage: "checkmark")
                    } else {
                        Text(option.title)
                    }
                }
            }
        } label: {
            HStack(spacing: 4) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 11.5))
                Text(verbatim: zoom.title)
                    .font(.system(size: 12, weight: .medium).monospacedDigit())
            }
        }
        .fixedSize()
        .help(L10n.preview("Preview zoom scale"))
        .accessibilityLabel(L10n.preview("Preview zoom"))
    }
}

// MARK: - Footer Bar

private struct PreviewFooterBar: View {
    @ObservedObject var document: PresetDocument
    @ObservedObject var state: CustomizerState
    @ObservedObject var footerModel: PreviewFooterModel

    var body: some View {
        HStack(spacing: 10) {
            if let drag = footerModel.dragFeedback {
                dragSummaryView(drag)
            } else if let summary = footerModel.hoveredSummary ?? footerModel.selectedSummary {
                itemSummaryView(summary, isHovered: footerModel.hoveredSummary != nil)
            } else {
                Text(L10n.preview("Select an item in the preview to inspect or right-click for quick actions"))
                    .font(.system(size: 12))
                    .foregroundColor(.secondary)
                    .lineLimit(1)
            }

            Spacer(minLength: 10)

            if let drag = footerModel.dragFeedback {
                if drag.isNoOp {
                    Text(L10n.preview("Drop to keep position · Esc to cancel"))
                        .font(.system(size: 12))
                        .foregroundColor(.secondary)
                        .lineLimit(1)
                } else {
                    Text(verbatim: String(format: L10n.preview("Drop in %@ · Esc to cancel"), drag.targetAlign.title))
                        .font(.system(size: 12, weight: .medium))
                        .foregroundColor(TerminalTheme.green)
                        .lineLimit(1)
                }
            } else if footerModel.optionKeyHeld {
                HStack(spacing: 5) {
                    Image(systemName: "play.circle.fill")
                        .font(.system(size: 12.5))
                    Text(L10n.preview("Test mode: click an item to trigger its action"))
                        .font(.system(size: 12, weight: .medium))
                }
                .foregroundColor(.green)
                .lineLimit(1)
            } else {
                Text(L10n.preview("Drag reorder · Option-click test · Right-click menu · Double-click group"))
                    .font(.system(size: 12))
                    .foregroundColor(.secondary)
                    .lineLimit(1)
            }

            if footerModel.dragFeedback == nil && !document.gestures.isEmpty {
                Button {
                    state.selection = document.gestures.first?.id
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "hand.draw")
                            .font(.system(size: 11))
                        Text(String(format: L10n.preview("Gestures %ld"), document.gestures.count))
                            .font(.system(size: 11.5, weight: .medium).monospacedDigit())
                    }
                    .foregroundColor(.secondary)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(Color.secondary.opacity(0.12))
                    .clipShape(Capsule())
                }
                .buttonStyle(.plain)
                .help(L10n.preview("Jump to swipe gestures in the sidebar"))
            }
        }
    }

    private func dragSummaryView(_ drag: PreviewDragFeedback) -> some View {
        HStack(spacing: 7) {
            Text(L10n.preview("Dragging"))
                .font(.system(size: 11, weight: .semibold))
                .foregroundColor(TerminalTheme.green)
                .padding(.horizontal, 6)
                .padding(.vertical, 2)
                .background(TerminalTheme.green.opacity(0.16))
                .clipShape(RoundedRectangle(cornerRadius: 4.5, style: .continuous))

            Text(verbatim: drag.title)
                .font(.system(size: 12.5, weight: .semibold))
                .lineLimit(1)
                .truncationMode(.tail)

            if drag.constrainedToFixedAlign {
                Text(L10n.preview("Escape stays on the left"))
                    .font(.system(size: 12, weight: .medium))
                    .foregroundColor(.orange)
                    .lineLimit(1)
            } else {
                Text(verbatim: "→ \(drag.targetAlign.title)")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundColor(.secondary)
                    .lineLimit(1)
            }
        }
    }

    private func itemSummaryView(_ summary: PreviewItemSummary, isHovered: Bool) -> some View {
        HStack(spacing: 7) {
            Text(isHovered
                 ? L10n.preview("Hover")
                 : L10n.preview("Selected"))
                .font(.system(size: 11, weight: .semibold))
                .foregroundColor(isHovered ? TerminalTheme.textSecondary : TerminalTheme.green)
                .padding(.horizontal, 6)
                .padding(.vertical, 2)
                .background((isHovered ? TerminalTheme.textSecondary : TerminalTheme.green).opacity(0.14))
                .clipShape(RoundedRectangle(cornerRadius: 4.5, style: .continuous))

            Text(verbatim: summary.title)
                .font(.system(size: 12.5, weight: .semibold))
                .lineLimit(1)
                .truncationMode(.tail)

            Text(verbatim: "· \(summary.align.title)")
                .font(.system(size: 12))
                .foregroundColor(.secondary)

            if summary.width > 0 {
                let widthLabel = summary.isFixedWidth
                    ? String(format: L10n.preview("%g pt"), summary.width)
                    : String(format: L10n.preview("Auto %g pt"), summary.width)
                Text(verbatim: "· \(widthLabel)")
                    .font(.system(size: 12).monospacedDigit())
                    .foregroundColor(.secondary)
            }

            if let tag = statusTag(for: summary) {
                Text(verbatim: tag.text)
                    .font(.system(size: 11, weight: .medium))
                    .foregroundColor(tag.color)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 2)
                    .background(tag.color.opacity(0.14))
                    .clipShape(Capsule())
                    .lineLimit(1)
            }
        }
    }

    private func statusTag(for summary: PreviewItemSummary) -> (text: String, color: Color)? {
        switch summary.status {
        case .draft:
            return (L10n.preview("Draft"), .orange)
        case .hiddenEmptyOutput:
            return (L10n.preview("Empty output"), .secondary)
        case .conditionalHidden:
            return (L10n.preview("App-specific"), .purple)
        case .live:
            return summary.isGroup ? (L10n.preview("Group"), TerminalTheme.green) : nil
        }
    }
}

// MARK: - NSViewRepresentable Bridge

private struct PreviewStripBridge: NSViewRepresentable {
    @ObservedObject var document: PresetDocument
    @ObservedObject var state: CustomizerState
    let runtime: RunningTouchBar
    let controlStrip: PreviewControlStrip
    let zoom: PreviewZoom
    let showZones: Bool
    let showHiddenItems: Bool
    let models: PreviewLiveModels

    func makeNSView(context: Context) -> LivePreviewStrip { LivePreviewStrip() }

    func updateNSView(_ strip: LivePreviewStrip, context: Context) {
        state.strip = strip
        if state.previewActive {
            let header = models.header
            let footer = models.footer
            strip.onMetricsChange = { [weak header] in header?.metrics = $0 }
            strip.onHoverSummaryChange = { [weak footer] in footer?.hoveredSummary = $0 }
            strip.onSelectedSummaryChange = { [weak footer] in footer?.selectedSummary = $0 }
            strip.onDragFeedbackChange = { [weak footer] in footer?.dragFeedback = $0 }
            strip.onOptionKeyChange = { [weak footer] in footer?.optionKeyHeld = $0 }
            strip.update(
                document: document,
                state: state,
                controller: runtime,
                controlStrip: controlStrip,
                zoom: zoom,
                showZones: showZones,
                showHiddenItems: showHiddenItems
            )
        } else {
            strip.disconnect()
        }
    }

    static func dismantleNSView(_ strip: LivePreviewStrip, coordinator: ()) { strip.disconnect() }
}
