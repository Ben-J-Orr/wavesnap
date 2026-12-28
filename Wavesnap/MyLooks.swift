import SwiftUI

/// The Mac's colour picker, open on the user's own colour. The backdrop follows it as it changes.
@MainActor
final class OwnColour: NSObject {
    static let shared = OwnColour()

    /// The colour picked last, which stays on offer after another one is used.
    private(set) var last: Palette? = (UserDefaults.standard.object(forKey: "ownColour") as? Int).flatMap(UInt32.init(exactly:))
        .map { Palette(own: Palette("", crest: $0, glow: $0, base: $0).glow) }

    func open() {
        let model = AppModel.shared
        let start = model.look.palette.isOwn ? model.look.palette : last ?? Palette(own: model.look.palette.glow)
        use(start)
        let panel = NSColorPanel.shared
        panel.setTarget(nil)            // so that setting the colour here isn't taken for a choice
        panel.showsAlpha = false
        panel.mode = .wheel
        panel.color = NSColor(srgbRed: CGFloat(start.glow.x), green: CGFloat(start.glow.y), blue: CGFloat(start.glow.z), alpha: 1)
        panel.setTarget(self)
        panel.setAction(#selector(changed(_:)))
        panel.orderFront(nil)
    }

    func close() {
        guard NSColorPanel.sharedColorPanelExists else { return }
        NSColorPanel.shared.setTarget(nil)
        NSColorPanel.shared.orderOut(nil)
    }

    @objc private func changed(_ panel: NSColorPanel) {
        guard let colour = panel.color.usingColorSpace(.sRGB) else { return }
        use(Palette(own: SIMD3(Float(colour.redComponent), Float(colour.greenComponent), Float(colour.blueComponent))))
    }

    private func use(_ palette: Palette) {
        last = palette
        UserDefaults.standard.set(Int(palette.hex), forKey: "ownColour")
        if AppModel.shared.look.palette != palette { AppModel.shared.look.palette = palette }
    }
}

/// The swatch after the eight colours: a ring of every colour until one has been picked.
struct OwnSwatch: View {
    @Environment(\.theme) private var theme
    @Environment(AppModel.self) private var model
    @State private var hovered = false

    var body: some View {
        let own = model.look.palette.isOwn ? model.look.palette : OwnColour.shared.last
        let selected = model.look.palette.isOwn
        Button { OwnColour.shared.open() } label: {
            ZStack {
                Circle().fill(AngularGradient(colors: [.red, .yellow, .green, .cyan, .blue, .purple, .red], center: .center))
                if let own { Circle().fill(own.glowColor).padding(4) }
                Image(systemName: "eyedropper")
                    .font(.system(size: 10, weight: .bold))
                    .foregroundStyle(.white)
                    .shadow(color: .black.opacity(0.7), radius: 1.5)
            }
            .frame(width: 26, height: 26)
            .padding(3)
            .overlay { Circle().strokeBorder(selected ? theme.accent : .white.opacity(hovered ? 0.35 : 0), lineWidth: 1.5) }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovered = $0 }
        .chromeFocusRing(Circle(), dx: 3, dy: 3)
        .tip("Pick any colour")
        .accessibilityLabel("Your own colour")
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

/// The looks saved to use again: backdrop, frame, shape and watermark in one click.
struct MyLooksControls: View {
    @Environment(AppModel.self) private var model
    @State private var renaming: UUID?

    var body: some View {
        let saved = SavedLooks.shared
        HStack(spacing: 14) {
            Button {
                renaming = saved.add(model.look).id
            } label: {
                VStack(spacing: 6) {
                    Image(systemName: "plus").font(.system(size: 15, weight: .medium))
                    Text("Save this look").font(.system(size: 11, weight: .medium)).fixedSize()
                }
                .foregroundStyle(.white.opacity(0.92))
                .frame(width: 96, height: 60)
                .background(.white.opacity(0.07), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                .overlay {
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .strokeBorder(.white.opacity(0.28), style: StrokeStyle(lineWidth: 1, dash: [4, 3]))
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .chromeFocusRing(RoundedRectangle(cornerRadius: 10, style: .continuous))
            .disabled(saved.contains(model.look))
            .opacity(saved.contains(model.look) ? 0.4 : 1)
            .tip("Keeps the backdrop, frame, shape and watermark you have now")
            .padding(.bottom, 21)

            if saved.items.isEmpty {
                VStack(alignment: .leading, spacing: 3) {
                    Text("Use a look again in one click").font(.system(size: 13, weight: .medium))
                    Text("Saves the backdrop, frame, shape and watermark together.")
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                }
                .padding(.bottom, 21)
            } else {
                ScrollView(.horizontal) {
                    HStack(spacing: 10) {
                        ForEach(saved.items) { LookTile(item: $0, renaming: $renaming) }
                    }
                    .padding(3)
                }
                .scrollIndicators(.never)
            }
        }
        .frame(maxHeight: .infinity)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("My looks")
    }
}

private struct LookTile: View {
    let item: SavedLooks.Item
    @Binding var renaming: UUID?
    @Environment(\.theme) private var theme
    @Environment(AppModel.self) private var model
    @State private var hovered = false
    @State private var name = ""
    @FocusState private var typing: Bool

    var body: some View {
        let selected = model.look == item.look
        VStack(spacing: 5) {
            Button { model.look = item.look } label: {
                Group {
                    if let small = LookThumbnails.image(item.look) {
                        Image(decorative: small, scale: 2).resizable().aspectRatio(contentMode: .fill)
                    } else {
                        item.look.palette.glowColor
                    }
                }
                .frame(width: 90, height: 54)
                .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                .padding(3)
                .overlay {
                    RoundedRectangle(cornerRadius: 9, style: .continuous)
                        .strokeBorder(selected ? theme.accent : .white.opacity(hovered ? 0.35 : 0), lineWidth: 1.5)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .chromeFocusRing(RoundedRectangle(cornerRadius: 10, style: .continuous), dx: 2, dy: 2)
            .tip("Use \(item.name)")
            .accessibilityLabel("Use the look \(item.name)")
            .accessibilityAddTraits(selected ? .isSelected : [])
            .overlay(alignment: .topTrailing) {
                Menu { choices } label: {
                    Image(systemName: "ellipsis")
                        .font(.system(size: 10, weight: .bold))
                        .foregroundStyle(.white)
                        .frame(width: 20, height: 20)
                        .background(.black.opacity(0.65), in: Circle())
                }
                .menuStyle(.button)
                .buttonStyle(.plain)
                .menuIndicator(.hidden)
                .fixedSize()
                .padding(6)
                .opacity(hovered ? 1 : 0)
                .accessibilityLabel("More for \(item.name)")
            }

            Group {
                if renaming == item.id {
                    TextField("Name", text: $name)
                        .textFieldStyle(.plain)
                        .multilineTextAlignment(.center)
                        .focused($typing)
                        .onSubmit(finish)
                        .onExitCommand { renaming = nil }
                        .onAppear { name = item.name; typing = true }
                        .onChange(of: typing) { was, now in if was, !now { finish() } }
                        .padding(.horizontal, 4)
                        .background(.white.opacity(0.12), in: RoundedRectangle(cornerRadius: 4))
                } else {
                    Text(item.name).lineLimit(1).truncationMode(.tail)
                        .foregroundStyle(selected || hovered ? .primary : .secondary)
                }
            }
            .font(.system(size: 11, weight: selected ? .semibold : .regular))
            .frame(width: 96, height: 16)
        }
        .onHover { hovered = $0 }
        .animation(.easeInOut(duration: hovered ? 0.18 : 0.3), value: hovered)
        .contextMenu { choices }
    }

    @ViewBuilder
    private var choices: some View {
        Button("Rename") { renaming = item.id }
        Button("Update to the look showing now") { SavedLooks.shared.replace(item.id, with: model.look); model.prunePictures() }
            .disabled(model.look == item.look)
        Divider()
        Button("Delete", role: .destructive) { SavedLooks.shared.remove(item.id); model.prunePictures() }
    }

    private func finish() {
        guard renaming == item.id else { return }
        SavedLooks.shared.rename(item.id, to: name)
        renaming = nil
    }
}

/// Small stills of whole looks, on a plain white card.
@MainActor
private enum LookThumbnails {
    private static var cache: [String: CGImage] = [:]
    private static let card: CGImage? = {
        let context = CGContext(data: nil, width: 300, height: 180, bitsPerComponent: 8, bytesPerRow: 0, space: Pixels.sRGB,
                                bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)
        context?.setFillColor(CGColor(gray: 1, alpha: 1))
        context?.fill(CGRect(x: 0, y: 0, width: 300, height: 180))
        context?.setFillColor(CGColor(gray: 0.82, alpha: 1))
        for (y, width) in [(130, 150), (95, 220), (60, 190)] { context?.fill(CGRect(x: 30, y: y, width: width, height: 14)) }
        return context?.makeImage()
    }()

    static func image(_ look: Look) -> CGImage? {
        let key = look.stored.sorted { $0.key < $1.key }.map { "\($0.key)=\($0.value)" }.joined(separator: ";")
        if let known = cache[key] { return known }
        let image = card.flatMap { Composer.dress(shot: $0, look: look)?.picture }
        cache[key] = image
        return image
    }
}
