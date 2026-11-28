import SwiftUI
import PencilKit

// The browser's look: its colors, and the icons and artwork you draw for it yourself.

/// Something in the browser you can replace with your own drawing.
enum BrowserArt: String, CaseIterable, Identifiable {
    case back, forward, reload, stop, newTab, closeTab, bookmark, bookmarked, clip, menu
    /// A strip drawn across the toolbar, behind its buttons.
    case toolbarBackdrop
    /// A picture for the page a new tab starts on.
    case startPage

    var id: String { rawValue }

    var title: String {
        switch self {
        case .back: return "Back"
        case .forward: return "Forward"
        case .reload: return "Reload"
        case .stop: return "Stop"
        case .newTab: return "New Tab"
        case .closeTab: return "Close Tab"
        case .bookmark: return "Bookmark"
        case .bookmarked: return "Bookmarked"
        case .clip: return "Clip"
        case .menu: return "Menu"
        case .toolbarBackdrop: return "Toolbar Backdrop"
        case .startPage: return "Start Page Picture"
        }
    }

    /// The standard symbol, shown until you draw your own.
    var systemImage: String {
        switch self {
        case .back: return "chevron.left"
        case .forward: return "chevron.right"
        case .reload: return "arrow.clockwise"
        case .stop: return "xmark"
        case .newTab: return "plus"
        case .closeTab: return "xmark"
        case .bookmark: return "bookmark"
        case .bookmarked: return "bookmark.fill"
        case .clip: return "paperclip"
        case .menu: return "ellipsis.circle"
        case .toolbarBackdrop: return "rectangle.and.pencil.and.ellipsis"
        case .startPage: return "photo"
        }
    }

    var isIcon: Bool { self != .toolbarBackdrop && self != .startPage }

    /// The size of the sheet you draw on, in points.
    var canvasSize: CGSize {
        switch self {
        case .toolbarBackdrop: return CGSize(width: 560, height: 88)
        case .startPage: return CGSize(width: 480, height: 300)
        default: return CGSize(width: 240, height: 240)
        }
    }

    static var icons: [BrowserArt] { allCases.filter(\.isIcon) }
}

/// A ready-made set of colors for the browser.
struct BrowserColorPreset: Identifiable, Equatable {
    var name: String
    var accentHex: String
    var toolbarHex: String
    var activeTabHex: String

    var id: String { name }

    static let all: [BrowserColorPreset] = [
        BrowserColorPreset(name: "BelloBook", accentHex: "", toolbarHex: "", activeTabHex: ""),
        BrowserColorPreset(name: "Parchment", accentHex: "8B4A2E", toolbarHex: "F3EAD9", activeTabHex: "FBF9F5"),
        BrowserColorPreset(name: "Sage", accentHex: "3F7A56", toolbarHex: "E3ECE4", activeTabHex: "F6FAF6"),
        BrowserColorPreset(name: "Lavender", accentHex: "6B4EFF", toolbarHex: "E9E6FA", activeTabHex: "F8F7FF"),
        BrowserColorPreset(name: "Terracotta", accentHex: "C0643F", toolbarHex: "F5E3DA", activeTabHex: "FFF8F4"),
        BrowserColorPreset(name: "Midnight", accentHex: "7AA2FF", toolbarHex: "1B1D26", activeTabHex: "2B2F3D"),
        BrowserColorPreset(name: "Graphite", accentHex: "E0E2E8", toolbarHex: "2A2B2F", activeTabHex: "3C3D43"),
    ]
}

/// The colors the pane is drawn with, worked out from the settings.
struct BrowserPalette {
    var accent: Color
    var toolbar: Color
    var activeTab: Color
    /// Text and icons on the toolbar: light on a dark toolbar, dark on a light one.
    var onToolbar: Color
    var isDark: Bool?

    init(_ settings: BrowserSettings) {
        accent = settings.accentHex.isEmpty ? Style.accent : Color(hex: settings.accentHex)
        if settings.toolbarHex.isEmpty {
            toolbar = .chrome
            onToolbar = .primary
            isDark = nil
        } else {
            toolbar = Color(hex: settings.toolbarHex)
            let dark = Self.luminance(settings.toolbarHex) < 0.45
            onToolbar = dark ? .white : Color(hex: "1F2430")
            isDark = dark
        }
        activeTab = settings.activeTabHex.isEmpty ? Color(uiColor: .systemBackground) : Color(hex: settings.activeTabHex)
    }

    /// How bright a color looks, 0 (black) to 1 (white).
    static func luminance(_ hex: String) -> Double {
        let value = UInt64(hex.trimmingCharacters(in: CharacterSet(charactersIn: "#")), radix: 16) ?? 0
        let red = Double((value >> 16) & 0xFF) / 255, green = Double((value >> 8) & 0xFF) / 255, blue = Double(value & 0xFF) / 255
        return 0.2126 * red + 0.7152 * green + 0.0722 * blue
    }
}

extension Color {
    /// "RRGGBB", for saving a color chosen in a color picker.
    var hexString: String {
        var red: CGFloat = 0, green: CGFloat = 0, blue: CGFloat = 0, alpha: CGFloat = 0
        UIColor(self).getRed(&red, green: &green, blue: &blue, alpha: &alpha)
        func part(_ value: CGFloat) -> Int { Int((min(1, max(0, value)) * 255).rounded()) }
        return String(format: "%02X%02X%02X", part(red), part(green), part(blue))
    }
}

/// Holds what you have drawn for the browser. Each drawing is kept twice: as ink, so you can
/// carry on editing it, and as a picture, which is what the pane shows.
@MainActor
final class BrowserThemeStore: ObservableObject {
    static let shared = BrowserThemeStore()

    @Published private(set) var images: [String: UIImage] = [:]

    private let folder: URL

    private init() {
        folder = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("BrowserTheme", isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        for art in BrowserArt.allCases {
            if let data = try? Data(contentsOf: imageURL(art)), let image = UIImage(data: data, scale: 3) {
                images[art.rawValue] = image
            }
        }
    }

    private func imageURL(_ art: BrowserArt) -> URL { folder.appendingPathComponent(art.rawValue + ".png") }
    private func inkURL(_ art: BrowserArt) -> URL { folder.appendingPathComponent(art.rawValue + ".drawing") }

    func image(_ art: BrowserArt) -> UIImage? { images[art.rawValue] }

    var hasDrawings: Bool { !images.isEmpty }

    /// The ink drawn for this piece so far, to carry on from.
    func drawing(for art: BrowserArt) -> PKDrawing {
        (try? Data(contentsOf: inkURL(art))).flatMap { try? PKDrawing(data: $0) } ?? PKDrawing()
    }

    /// Saves a drawing. An empty one puts the standard look back.
    func save(_ drawing: PKDrawing, for art: BrowserArt) {
        guard !drawing.strokes.isEmpty else {
            remove(art)
            return
        }
        // Drawn as on a light sheet, whatever the iPad is set to: in Dark Mode PencilKit would
        // otherwise turn dark ink light, and the saved picture would come out in other colors.
        var image = UIImage()
        UITraitCollection(userInterfaceStyle: .light).performAsCurrent {
            image = drawing.image(from: CGRect(origin: .zero, size: art.canvasSize), scale: 3)
        }
        try? drawing.dataRepresentation().write(to: inkURL(art), options: .atomic)
        try? image.pngData()?.write(to: imageURL(art), options: .atomic)
        images[art.rawValue] = image
    }

    func remove(_ art: BrowserArt) {
        try? FileManager.default.removeItem(at: inkURL(art))
        try? FileManager.default.removeItem(at: imageURL(art))
        images[art.rawValue] = nil
    }

    func removeAll() {
        for art in BrowserArt.allCases { remove(art) }
    }
}

/// An icon in the browser: your drawing if you made one, otherwise the standard symbol.
struct BrowserIcon: View {
    let art: BrowserArt
    var size: CGFloat = 20
    @ObservedObject private var theme = BrowserThemeStore.shared
    @ObservedObject private var store = BrowserStore.shared

    init(_ art: BrowserArt, size: CGFloat = 20) {
        self.art = art
        self.size = size
    }

    var body: some View {
        if store.state.settings.useDrawnIcons, let image = theme.image(art) {
            Image(uiImage: image)
                .renderingMode(store.state.settings.keepInkColors ? .original : .template)
                .resizable()
                .scaledToFit()
                .frame(width: size, height: size)
        } else {
            Image(systemName: art.systemImage)
                .font(.system(size: size * 0.8, weight: .medium))
                .frame(width: size, height: size)
        }
    }
}

// MARK: - Drawing your own

/// A PencilKit sheet to draw one piece of the theme on.
private struct ThemeDrawingCanvas: UIViewRepresentable {
    @Binding var drawing: PKDrawing
    var tool: PKTool

    func makeCoordinator() -> Coordinator { Coordinator(drawing: $drawing) }

    func makeUIView(context: Context) -> PKCanvasView {
        let canvas = PKCanvasView()
        canvas.drawingPolicy = .anyInput // a finger works too; there is nothing to scroll here
        canvas.overrideUserInterfaceStyle = .light // the sheet is always light, so ink keeps its color
        canvas.backgroundColor = .clear
        canvas.isOpaque = false
        canvas.isScrollEnabled = false
        canvas.drawing = drawing
        canvas.tool = tool
        canvas.delegate = context.coordinator
        return canvas
    }

    func updateUIView(_ canvas: PKCanvasView, context: Context) {
        context.coordinator.drawing = $drawing
        canvas.tool = tool
        if canvas.drawing != drawing { canvas.drawing = drawing }
    }

    final class Coordinator: NSObject, PKCanvasViewDelegate {
        var drawing: Binding<PKDrawing>

        init(drawing: Binding<PKDrawing>) {
            self.drawing = drawing
        }

        func canvasViewDrawingDidChange(_ canvasView: PKCanvasView) {
            if drawing.wrappedValue != canvasView.drawing { drawing.wrappedValue = canvasView.drawing }
        }
    }
}

/// Draw one icon or picture for the browser.
struct BrowserArtEditor: View {
    let art: BrowserArt
    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var theme = BrowserThemeStore.shared
    @State private var drawing = PKDrawing()
    @State private var inkHex = "1F2430"
    @State private var erasing = false
    @State private var loaded = false

    private let inks = ["1F2430", "0A60FF", "8B4A2E", "2E9452", "C0392B", "6B4EFF", "E0A100", "FFFFFF"]

    private var instructions: String {
        switch art {
        case .toolbarBackdrop: return "Draw anything you like. It is shown across the toolbar, behind its buttons."
        case .startPage: return "Draw a picture for the page a new tab starts on."
        default: return "Draw your \(art.title) icon. Fill the square: it is shown small."
        }
    }

    private var tool: PKTool {
        erasing ? PKEraserTool(.vector) : PKInkingTool(.pen, color: UIColor(Color(hex: inkHex)), width: art.isIcon ? 9 : 5)
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 18) {
                Text(instructions)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)

                ZStack {
                    RoundedRectangle(cornerRadius: Style.cardRadius).fill(Color.paper)
                    // The standard symbol, faintly, to draw over.
                    if art.isIcon, drawing.strokes.isEmpty {
                        Image(systemName: art.systemImage)
                            .font(.system(size: 120, weight: .regular))
                            .foregroundStyle(Color.secondary.opacity(0.18))
                    }
                    ThemeDrawingCanvas(drawing: $drawing, tool: tool)
                }
                .frame(width: art.canvasSize.width, height: art.canvasSize.height)
                .overlay(RoundedRectangle(cornerRadius: Style.cardRadius).strokeBorder(Color.hairline))
                .ambientShadow()

                HStack(spacing: 10) {
                    ForEach(inks, id: \.self) { hex in
                        Button {
                            inkHex = hex
                            erasing = false
                        } label: {
                            Circle()
                                .fill(Color(hex: hex))
                                .frame(width: 28, height: 28)
                                .overlay(Circle().strokeBorder(Color.hairline))
                                .overlay(Circle().strokeBorder(Style.selection, lineWidth: inkHex == hex && !erasing ? 3 : 0).padding(-4))
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Ink color")
                    }
                    Divider().frame(height: 28)
                    Button {
                        erasing.toggle()
                    } label: {
                        Image(systemName: "eraser")
                            .font(.system(size: 18))
                            .frame(width: 40, height: 36)
                            .background(erasing ? Style.selection.opacity(0.15) : .clear, in: RoundedRectangle(cornerRadius: 8))
                    }
                    .accessibilityLabel("Eraser")
                    Button("Clear") { drawing = PKDrawing() }
                        .disabled(drawing.strokes.isEmpty)
                }
                Spacer(minLength: 0)
            }
            .padding(24)
            .navigationTitle(art.title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        theme.save(drawing, for: art)
                        Style.tap()
                        dismiss()
                    }
                    .bold()
                }
            }
            .onAppear {
                guard !loaded else { return }
                loaded = true
                drawing = theme.drawing(for: art)
            }
        }
        // A finger draws here, so a downward stroke mustn't pull the sheet shut.
        .interactiveDismissDisabled()
        .wideSheet()
    }
}

/// Every piece of the browser you can draw, as a grid to pick from.
struct BrowserThemeStudio: View {
    @ObservedObject private var theme = BrowserThemeStore.shared
    @ObservedObject private var store = BrowserStore.shared
    @State private var editing: BrowserArt?
    @State private var confirmingReset = false

    private let columns = [GridItem(.adaptive(minimum: 104), spacing: 14)]

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                Text("Tap anything to draw your own version of it. What you draw replaces the standard look right away, and you can come back and change it.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)

                LazyVGrid(columns: columns, spacing: 14) {
                    ForEach(BrowserArt.allCases) { art in
                        Button { editing = art } label: { tile(art) }
                            .buttonStyle(.plain)
                            .contextMenu {
                                if theme.image(art) != nil {
                                    Button("Use the Standard Look", role: .destructive) { theme.remove(art) }
                                }
                            }
                    }
                }

                Toggle("Use My Drawings", isOn: $store.state.settings.useDrawnIcons)
                Toggle("Keep My Ink Colors", isOn: $store.state.settings.keepInkColors)
                Text("With Keep My Ink Colors off, your icons take the browser's accent color.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)

                if theme.hasDrawings {
                    Button("Remove All My Drawings", role: .destructive) { confirmingReset = true }
                }
            }
            .padding(20)
        }
        .navigationTitle("Draw Your Own Theme")
        .navigationBarTitleDisplayMode(.inline)
        .sheet(item: $editing) { art in BrowserArtEditor(art: art) }
        .confirmationDialog("Remove everything you drew for the browser?", isPresented: $confirmingReset, titleVisibility: .visible) {
            Button("Remove All", role: .destructive) { theme.removeAll() }
        }
    }

    private func tile(_ art: BrowserArt) -> some View {
        VStack(spacing: 8) {
            ZStack {
                RoundedRectangle(cornerRadius: Style.controlRadius).fill(Color.paper)
                if let image = theme.image(art) {
                    Image(uiImage: image).resizable().scaledToFit().padding(art.isIcon ? 12 : 4)
                } else {
                    Image(systemName: art.systemImage)
                        .font(.system(size: 26))
                        .foregroundStyle(.secondary)
                }
            }
            .frame(height: 76)
            .overlay(RoundedRectangle(cornerRadius: Style.controlRadius)
                .strokeBorder(theme.image(art) != nil ? Style.selection : Color.hairline, lineWidth: theme.image(art) != nil ? 2 : 1))
            Text(art.title).font(.caption).lineLimit(1)
        }
    }
}
