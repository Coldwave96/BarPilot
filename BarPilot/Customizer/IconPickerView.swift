//
//  IconPickerView.swift
//  BarPilot
//
//  Popover content for choosing one of the bundled icons (IconLibrary) for an item's "image".
//

import AppKit
import SwiftUI

private final class IconPickerHoverModel: ObservableObject {
    @Published var hovered: IconInfo?
}

struct IconPickerView: View {
    /// Name of the currently chosen icon, highlighted in the grid.
    let selected: String?
    let onSelect: (String) -> Void

    @State private var query = ""
    // Plain reference wrapper so hover updates only re-render the footer caption and hovered cell.
    @State private var hoverModel = IconPickerHoverModel()
    @FocusState private var searchFocused: Bool

    private let columns = [GridItem(.adaptive(minimum: 40, maximum: 40), spacing: 4)]

    /// Available icons and their loaded template images, cached once to avoid reloading icons on updates.
    private static let availableIcons: [(info: IconInfo, image: NSImage)] = IconLibrary.all.compactMap { icon in
        IconLibrary.image(named: icon.name).map { (icon, $0) }
    }

    private var matches: [(info: IconInfo, image: NSImage)] {
        let terms = query.lowercased().split(separator: " ").map(String.init)
        guard !terms.isEmpty else { return Self.availableIcons }
        return Self.availableIcons.filter { entry in
            let icon = entry.info
            return terms.allSatisfy {
                icon.title.lowercased().contains($0)
                    || icon.name.contains($0)
                    || icon.category.rawValue.lowercased().contains($0)
                    || icon.category.title.lowercased().contains($0)
            }
        }
    }

    var body: some View {
        VStack(spacing: 8) {
            TextField("Search icons", text: $query)
                .terminalInput()
                .focused($searchFocused)
                .accessibilityLabel("Search icons")
            let shown = matches
            if shown.isEmpty {
                let message = query.isEmpty
                    ? NSLocalizedString("No icons are installed.", bundle: L10n.bundle, comment: "Icon picker empty state")
                    : String(format: NSLocalizedString("No icons match “%@”.", bundle: L10n.bundle, comment: "Icon picker no match; %@ = search query"), query)
                Text(verbatim: message)
                    .foregroundColor(.secondary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 12) {
                        ForEach(IconCategory.allCases, id: \.self) { category in
                            let icons = shown.filter { $0.info.category == category }
                            if !icons.isEmpty {
                                VStack(alignment: .leading, spacing: 4) {
                                    Text(verbatim: category.title).font(.caption).foregroundColor(.secondary)
                                        .accessibilityAddTraits(.isHeader)
                                    LazyVGrid(columns: columns, alignment: .leading, spacing: 4) {
                                        ForEach(icons, id: \.info.id) { entry in
                                            IconPickerCell(
                                                icon: entry.info,
                                                image: entry.image,
                                                isSelected: entry.info.name == selected,
                                                hoverModel: hoverModel,
                                                onSelect: onSelect
                                            )
                                        }
                                    }
                                }
                            }
                        }
                    }
                    .padding(.vertical, 2)
                }
            }
            IconPickerCaption(hoverModel: hoverModel, selected: selected)
        }
        .padding(12)
        .frame(width: 320, height: 380)
        .background(TerminalTheme.canvas)
        .preferredColorScheme(.dark)
        .tint(TerminalTheme.green)
        .font(TerminalTheme.font(size: 11.5))
        .onAppear { searchFocused = true }
    }
}

private struct IconPickerCaption: View {
    @ObservedObject var hoverModel: IconPickerHoverModel
    let selected: String?

    var body: some View {
        Text(verbatim: (hoverModel.hovered ?? selected.flatMap(IconLibrary.info(for:)))?.title ?? " ")
            .font(.caption).foregroundColor(.secondary).lineLimit(1)
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}

private struct IconPickerCell: View {
    let icon: IconInfo
    let image: NSImage
    let isSelected: Bool
    let hoverModel: IconPickerHoverModel
    let onSelect: (String) -> Void

    @State private var isHovered = false

    var body: some View {
        Button { onSelect(icon.name) } label: {
            // Template image, tinted by the label colour so it follows light and dark appearance.
            Image(nsImage: image)
                .renderingMode(.template)
                .resizable().scaledToFit()
                .frame(width: 22, height: 22)
                .foregroundColor(isSelected ? TerminalTheme.canvas : TerminalTheme.textPrimary)
                .frame(width: 40, height: 40)
                .background(
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill(isSelected ? TerminalTheme.green : TerminalTheme.textPrimary.opacity(isHovered ? 0.12 : 0.05))
                )
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { inside in
            isHovered = inside
            if inside {
                hoverModel.hovered = icon
            } else if hoverModel.hovered == icon {
                hoverModel.hovered = nil
            }
        }
        .help(icon.title)
        .accessibilityLabel(icon.title)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}
