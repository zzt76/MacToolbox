import AppKit
import Observation
import SwiftUI

/// What a preview panel shows: Dock Previews' and the window switcher's.
@MainActor
@Observable
final class PreviewModel {
    var appName = ""
    var appIcon: NSImage?
    var groups: [PreviewGroup] = []
    var thumbnails: [CGWindowID: CGImage] = [:]
    var layout = PreviewLayout(count: 1, edge: .bottom, tileWidth: 200)
    /// The tile the keyboard has picked, in the window switcher.
    var selected: String?
    /// Icons by process, shown on each tile when tiles come from several apps.
    var badges: [pid_t: NSImage] = [:]
    @ObservationIgnored var pick: (PreviewTile) -> Void = { _ in }
}

/// A floating panel. It never takes focus from the app you're in.
final class PreviewPanel: NSPanel {
    convenience init(model: PreviewModel) {
        self.init(content: PreviewContent(model: model))
    }

    init<Content: View>(content: Content) {
        super.init(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel],
                   backing: .buffered, defer: true)
        // Above the Dock (level 20), so the Dock's name label stays under the
        // preview. Not `isFloatingPanel`: setting it drops the level to 3.
        level = .popUpMenu
        hidesOnDeactivate = false
        isOpaque = false
        backgroundColor = .clear
        hasShadow = true
        animationBehavior = .none
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient, .ignoresCycle]
        contentView = FirstClickHostingView(rootView: content)
    }

    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

/// Takes the first click, so a window can be picked without clicking twice.
private final class FirstClickHostingView<Content: View>: NSHostingView<Content> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

enum PanelStyle {
    /// The panel's corners. Groups and tiles inside use smaller ones, so the
    /// curves stay concentric.
    static let corner: CGFloat = 22
    static let groupCorner: CGFloat = 14
    static let tileCorner: CGFloat = 10
}

extension View {
    /// Liquid Glass on macOS 26 and later, like the Dock and menus, over a
    /// frosted layer; a frosted layer alone before that.
    ///
    /// Glass alone barely blurs what's behind it, so the Dock's name label,
    /// which the Dock preview covers, would still show through it. The
    /// frosted layer blurs it away, and keeps window pictures apart from
    /// whatever is behind the panel.
    @ViewBuilder
    func panelBackground() -> some View {
        let shape = RoundedRectangle(cornerRadius: PanelStyle.corner, style: .continuous)
        if #available(macOS 26, *) {
            self.glassEffect(.regular, in: shape)
                .background(.regularMaterial, in: shape)
        } else {
            self.background(.regularMaterial, in: shape)
                .overlay(shape.strokeBorder(Color(nsColor: .separatorColor), lineWidth: 0.5))
        }
    }
}

private struct PreviewContent: View {
    let model: PreviewModel

    var body: some View {
        let layout = model.layout
        VStack(alignment: .leading, spacing: PreviewLayout.spacing) {
            HStack(spacing: 6) {
                if let icon = model.appIcon {
                    Image(nsImage: icon).resizable().frame(width: 18, height: 18)
                }
                Text(model.appName).font(.headline).lineLimit(1)
            }
            .frame(height: PreviewLayout.header)
            .padding(.horizontal, 4)

            ScrollViewReader { proxy in
                ScrollView(.vertical) {
                    VStack(alignment: .leading, spacing: PreviewLayout.spacing) {
                        ForEach(model.groups) { group in
                            GroupView(group: group, model: model, layout: layout)
                        }
                    }
                }
                .scrollBounceBehavior(.basedOnSize)
                .scrollIndicators(.automatic)
                .onChange(of: model.selected) { _, id in
                    if let id { proxy.scrollTo(id) }
                }
            }
        }
        .padding(PreviewLayout.padding)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .panelBackground()
    }
}

/// One window's tiles, on a faint background when windows have tabs.
private struct GroupView: View {
    let group: PreviewGroup
    let model: PreviewModel
    let layout: PreviewLayout

    var body: some View {
        Grid(alignment: .topLeading, horizontalSpacing: PreviewLayout.spacing, verticalSpacing: PreviewLayout.spacing) {
            ForEach(0..<layout.rows(inGroup: group.tiles.count), id: \.self) { row in
                GridRow {
                    ForEach(group.tiles.dropFirst(row * layout.columns).prefix(layout.columns)) { tile in
                        TileView(tile: tile, image: tile.picture.flatMap { model.thumbnails[$0] },
                                 icon: model.badges[tile.window.pid] ?? model.appIcon,
                                 showsBadge: !model.badges.isEmpty,
                                 isSelected: model.selected == tile.id,
                                 layout: layout) { model.pick(tile) }
                            .id(tile.id)
                    }
                }
            }
        }
        .padding(layout.inset)
        .frame(width: layout.size.width - 2 * PreviewLayout.padding, alignment: .leading)
        .background {
            if layout.isGrouped {
                RoundedRectangle(cornerRadius: PanelStyle.groupCorner, style: .continuous)
                    .fill(Color.primary.opacity(0.06))
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(layout.isGrouped ? group.window.title : "")
    }
}

private struct TileView: View {
    let tile: PreviewTile
    let image: CGImage?
    let icon: NSImage?
    let showsBadge: Bool
    let isSelected: Bool
    let layout: PreviewLayout
    let pick: () -> Void
    @State private var hovering = false

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: PanelStyle.tileCorner, style: .continuous)
        VStack(spacing: 4) {
            ZStack {
                shape.fill(isSelected ? Color.accentColor.opacity(0.22)
                           : Color.primary.opacity(hovering ? 0.12 : 0.05))
                if tile.more > 0 {
                    Text("+\(tile.more)")
                        .font(.title2.weight(.medium))
                        .foregroundStyle(.secondary)
                } else if let image {
                    Image(decorative: image, scale: 2)
                        .resizable()
                        .aspectRatio(contentMode: .fit)
                        .clipShape(RoundedRectangle(cornerRadius: 4, style: .continuous))
                        .padding(6)
                } else if let icon {
                    Image(nsImage: icon).resizable().frame(width: 56, height: 56).opacity(0.8)
                }
            }
            .frame(width: layout.tileWidth, height: layout.imageHeight)
            .overlay(alignment: .bottomTrailing) {
                // Which app a picture belongs to, when tiles come from several.
                if showsBadge, image != nil, let icon {
                    Image(nsImage: icon).resizable().frame(width: 32, height: 32)
                        .shadow(radius: 2, y: 1)
                        .offset(x: 4, y: 6)
                }
            }
            .overlay(shape.strokeBorder(Color.accentColor, lineWidth: isSelected ? 3 : hovering ? 2 : 0))

            HStack(spacing: 4) {
                if tile.isFrontTab {
                    Circle().fill(Color.accentColor).frame(width: 5, height: 5)
                }
                Text(title)
                    .font(.caption)
                    .fontWeight(tile.isFrontTab || isSelected ? .semibold : .regular)
                    .foregroundStyle(tile.more > 0 ? .secondary : .primary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            .frame(width: layout.tileWidth, height: PreviewLayout.caption)
        }
        .contentShape(Rectangle())
        .onHover { hovering = $0 }
        .onTapGesture(perform: pick)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(title)
        .accessibilityAddTraits(tile.isFrontTab || isSelected ? [.isButton, .isSelected] : .isButton)
        .accessibilityAction { pick() }
    }

    private var title: String {
        if !tile.title.isEmpty { return tile.title }
        return tile.tabIndex == nil ? "Untitled window" : "Untitled tab"
    }
}
