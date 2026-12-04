// Flags: stars in front of pictures (table), groups and tags (outlines),
// one slot per flagged tag of the database (`TagFlag.slots`).

import AppKit
import PicDBCore
import SwiftUI

extension FlagColor {
    var nsColor: NSColor {
        switch self {
        case .red: .systemRed
        case .orange: .systemOrange
        case .yellow: .systemYellow
        case .green: .systemGreen
        case .blue: .systemBlue
        case .purple: .systemPurple
        case .pink: .systemPink
        case .gray: .systemGray
        }
    }

    var color: Color { Color(nsColor: nsColor) }

    /// A star in this color, e.g. for menu items.
    @MainActor var starImage: NSImage? { FlagStars.image(for: [self]) }
}

/// The flagged tags of a picture: star slots and their names.
struct FlaggedTags {
    let slots: [FlagColor?]
    /// Identifiers of the flagged tags, in the order of the flags.
    let names: String

    init(_ picture: PictureRecord, flags: [TagFlag]) {
        let tags = Dictionary(picture.tags.map { ($0.id, $0.identifier) },
                              uniquingKeysWith: { first, _ in first })
        slots = TagFlag.slots(flags, for: Set(tags.keys))
        names = flags.compactMap { tags[$0.tagID] }.joined(separator: ", ")
    }
}

/// A row of stars, an empty place for unset slots so stars line up.
struct FlagStars: View {
    let slots: [FlagColor?]

    var body: some View {
        if !slots.isEmpty {
            HStack(spacing: FlagStars.spacing) {
                ForEach(Array(slots.enumerated()), id: \.offset) { _, color in
                    Image(systemName: "star.fill")
                        .font(.system(size: FlagStars.pointSize))
                        .foregroundStyle(color?.color ?? .clear)
                        .frame(width: FlagStars.slotWidth)
                }
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(accessibilityText)
        }
    }

    private var accessibilityText: String {
        let colors = slots.compactMap { $0?.name }
        return colors.isEmpty ? "" : "Flags: " + colors.joined(separator: ", ")
    }

    nonisolated static let pointSize: CGFloat = 9
    nonisolated static let slotWidth: CGFloat = 11
    nonisolated static let spacing: CGFloat = 1

    /// Width of `count` slots.
    nonisolated static func width(_ count: Int) -> CGFloat {
        count == 0 ? 0 : CGFloat(count) * slotWidth + CGFloat(count - 1) * spacing
    }

    /// The stars as one image (table cells, menu items, thumbnails); nil
    /// without a set slot. `scale` enlarges them, e.g. on thumbnails.
    @MainActor static func image(for slots: [FlagColor?], scale: CGFloat = 1) -> NSImage? {
        guard slots.contains(where: { $0 != nil }) else { return nil }
        let key = "\(scale)|" + slots.map { $0?.rawValue ?? "-" }.joined(separator: ",")
        if let cached = cache[key] { return cached }
        let (slotWidth, spacing) = (slotWidth * scale, spacing * scale)
        let size = NSSize(width: width(slots.count) * scale, height: slotWidth)
        let stars = slots.map { color in
            color.flatMap { color in
                NSImage(systemSymbolName: "star.fill", accessibilityDescription: nil)?
                    .withSymbolConfiguration(
                        NSImage.SymbolConfiguration(pointSize: pointSize * scale, weight: .regular)
                            .applying(.init(paletteColors: [color.nsColor])))
            }
        }
        let image = NSImage(size: size, flipped: false) { _ in
            for (index, star) in stars.enumerated() {
                guard let star else { continue }
                let x = CGFloat(index) * (slotWidth + spacing) + (slotWidth - star.size.width) / 2
                star.draw(in: NSRect(x: x, y: (size.height - star.size.height) / 2,
                                     width: star.size.width, height: star.size.height))
            }
            return true
        }
        cache[key] = image
        return image
    }

    @MainActor private static var cache: [String: NSImage] = [:]
}

/// Flag of a tag in its detail view: None or a color. A new flag is
/// refused while all `TagFlag.limit` are in use.
struct FlagPicker: View {
    let tag: Tag
    let app: AppModel

    var body: some View {
        let current = app.flag(ofTag: tag.id)?.color
        let isFull = current == nil && app.flags.count >= TagFlag.limit
        Picker("Flag", selection: Binding(
            get: { current },
            set: { color in Task { await app.setFlag(color, forTag: tag.id) } })) {
            Text("None").tag(FlagColor?.none)
            Divider()
            ForEach(FlagColor.allCases, id: \.self) { color in
                Label {
                    Text(color.name)
                } icon: {
                    if let image = color.starImage { Image(nsImage: image) }
                }
                .tag(FlagColor?.some(color))
            }
        }
        .disabled(isFull)
        .help(isFull
              ? "All \(TagFlag.limit) flags are in use. Remove one to flag this tag."
              : "Pictures and groups with this tag show a star in this color.")
    }
}
