import AppKit
import Observation
import SwiftUI

/// What the switcher panel shows.
@MainActor
@Observable
final class SwitcherModel {
    var mode = SwitcherMode.apps
    var tiles: [PreviewTile] = []
    var layout = CardLayout.empty
    var thumbnails: [CGWindowID: CGImage] = [:]
    var icons: [pid_t: NSImage] = [:]
    var selected: Int?
    @ObservationIgnored var pick: (Int) -> Void = { _ in }
    @ObservationIgnored var act: (WindowAction, Int) -> Void = { _, _ in }
}

/// The cards, floating on glass.
struct SwitcherContent: View {
    let model: SwitcherModel

    var body: some View {
        let layout = model.layout
        ZStack(alignment: .topLeading) {
            ForEach(Array(model.tiles.enumerated()), id: \.element.id) { index, tile in
                if layout.frames.indices.contains(index) {
                    let frame = layout.frames[index]
                    SwitcherCard(tile: tile,
                                 title: title(tile),
                                 image: tile.picture.flatMap { model.thumbnails[$0] },
                                 icon: model.icons[tile.window.pid],
                                 isSelected: model.selected == index,
                                 pictureHeight: layout.pictureHeight,
                                 act: { model.act($0, index) }) { model.pick(index) }
                        .frame(width: frame.width, height: frame.height)
                        .offset(x: frame.minX, y: frame.minY)
                }
            }
        }
        .frame(width: layout.size.width, height: layout.size.height, alignment: .topLeading)
        .panelBackground()
    }

    private func title(_ tile: PreviewTile) -> String {
        if !tile.title.isEmpty { return tile.title }
        return tile.tabIndex == nil ? "Untitled window" : "Untitled tab"
    }
}

private struct SwitcherCard: View {
    let tile: PreviewTile
    let title: String
    let image: CGImage?
    let icon: NSImage?
    let isSelected: Bool
    let pictureHeight: CGFloat
    let act: (WindowAction) -> Void
    let pick: () -> Void
    @State private var hovering = false

    static let corner: CGFloat = 12
    /// How far the outline sits outside the card.
    static let gap: CGFloat = 4
    static let outline: CGFloat = 3

    var body: some View {
        let card = RoundedRectangle(cornerRadius: Self.corner, style: .continuous)
        VStack(spacing: 0) {
            HStack(spacing: 6) {
                if let icon {
                    Image(nsImage: icon).resizable().frame(width: 16, height: 16)
                }
                if tile.isFrontTab {
                    Circle().fill(Color.accentColor).frame(width: 5, height: 5)
                }
                Text(title)
                    .font(.callout.weight(.medium))
                    .lineLimit(1)
                    .truncationMode(.tail)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 2)
            .frame(height: CardLayout.header)

            ZStack {
                if tile.more > 0 {
                    Text("+\(tile.more)")
                        .font(.title.weight(.medium))
                        .foregroundStyle(.secondary)
                } else if let image {
                    Image(decorative: image, scale: 2)
                        .resizable()
                        .aspectRatio(contentMode: .fit)
                        .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                } else if let icon {
                    Image(nsImage: icon).resizable()
                        .frame(width: min(64, pictureHeight * 0.6), height: min(64, pictureHeight * 0.6))
                }
            }
            .frame(maxWidth: .infinity)
            .frame(height: pictureHeight)
            .overlay(alignment: .topLeading) {
                if hovering {
                    ActionButtons(actions: SwitcherLogic.actions(for: tile), act: act)
                        .padding(6)
                }
            }
        }
        .padding(CardLayout.inset)
        .background(card.fill(Color(nsColor: .windowBackgroundColor).opacity(hovering ? 0.75 : 0.55)))
        .overlay(card.strokeBorder(Color.primary.opacity(0.08), lineWidth: 0.5))
        // Just outside the card, following its corners.
        .overlay {
            RoundedRectangle(cornerRadius: Self.corner + Self.gap, style: .continuous)
                .strokeBorder(isSelected ? Color.accentColor : Color.primary.opacity(0.25),
                              lineWidth: isSelected ? Self.outline : hovering ? 1.5 : 0)
                .padding(-Self.gap - Self.outline)
        }
        .contentShape(Rectangle())
        .onHover { hovering = $0 }
        .onTapGesture(perform: pick)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(title)
        .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
        .accessibilityAction { pick() }
        .accessibilityActions {
            ForEach(SwitcherLogic.actions(for: tile), id: \.self) { action in
                Button(ActionButtons.name(action)) { act(action) }
            }
        }
    }
}

/// Round buttons over a card's picture, like a window's own: quit the app,
/// close, minimize, full screen.
private struct ActionButtons: View {
    let actions: [WindowAction]
    let act: (WindowAction) -> Void

    var body: some View {
        HStack(spacing: 6) {
            ForEach(actions, id: \.self) { action in
                Button { act(action) } label: {
                    Image(systemName: Self.symbol(action))
                        .font(.system(size: 9, weight: .bold))
                        .foregroundStyle(.white)
                        .frame(width: 20, height: 20)
                        .background(Self.color(action), in: Circle())
                        .overlay(Circle().strokeBorder(.black.opacity(0.15), lineWidth: 0.5))
                        .shadow(color: .black.opacity(0.25), radius: 1.5, y: 0.5)
                }
                .buttonStyle(.plain)
                .help(Self.name(action))
                .accessibilityLabel(Self.name(action))
            }
        }
    }

    static func symbol(_ action: WindowAction) -> String {
        switch action {
        case .quit: return "power"
        case .close: return "xmark"
        case .minimize: return "minus"
        case .fullScreen: return "arrow.up.left.and.arrow.down.right"
        }
    }

    static func color(_ action: WindowAction) -> Color {
        switch action {
        case .quit: return .purple
        case .close: return .red
        case .minimize: return .orange
        case .fullScreen: return .green
        }
    }

    static func name(_ action: WindowAction) -> String {
        switch action {
        case .quit: return "Quit App"
        case .close: return "Close Window"
        case .minimize: return "Minimize"
        case .fullScreen: return "Full Screen"
        }
    }
}
