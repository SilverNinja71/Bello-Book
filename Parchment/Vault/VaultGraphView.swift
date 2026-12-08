import SwiftUI

/// Pwedo's graph: every note a dot, every link a line. Drag to move around, pinch to zoom,
/// tap a dot to open its note.
struct VaultGraphView: View {
    /// The note that is open, which the graph marks (and can be narrowed to).
    let current: String?
    var onOpen: (VaultGraph.Node) -> Void

    @ObservedObject private var store = VaultStore.shared
    @AppStorage("vault.graph.local") private var localOnly = false
    @AppStorage("vault.graph.unwritten") private var showUnwritten = true

    private var graph: VaultGraph {
        let whole = VaultGraph(index: store.index, includeUnwritten: showUnwritten)
        if localOnly, let current { return whole.around(current, depth: 2) }
        return whole
    }

    var body: some View {
        let graph = self.graph
        return VStack(spacing: 0) {
            HStack(spacing: 14) {
                Picker("Show", selection: $localOnly) {
                    Text("Whole Vault").tag(false)
                    Text("Around This Note").tag(true)
                }
                .pickerStyle(.segmented)
                .frame(width: 280)
                .disabled(current == nil)
                Toggle("Notes not written yet", isOn: $showUnwritten)
                    .toggleStyle(.button)
                    .font(.subheadline)
                Spacer(minLength: 0)
                Text("\(graph.nodes.count) notes · \(graph.edges.count) links")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .padding(.horizontal, 14)
            .frame(height: 44)
            Divider()
            if graph.nodes.isEmpty {
                VStack(spacing: 8) {
                    Text("Nothing to show yet").font(.title3.bold())
                    Text("Link notes with [[double brackets]] and they appear here.").foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                VaultGraphCanvas(graph: graph, current: current, onOpen: onOpen)
            }
        }
    }
}

/// The drawing itself. It keeps the moving and zooming to itself, so that dragging doesn't
/// make the graph be worked out again.
private struct VaultGraphCanvas: View {
    let graph: VaultGraph
    let current: String?
    var onOpen: (VaultGraph.Node) -> Void

    @State private var places: [String: VaultGraph.Point] = [:]
    @State private var zoom: CGFloat = 1
    @State private var moved = CGSize.zero
    @GestureState private var pinching: CGFloat = 1
    @GestureState private var dragging = CGSize.zero

    var body: some View {
        GeometryReader { geometry in
            let view = Viewport(size: geometry.size, places: places, zoom: zoom * pinching,
                                moved: CGSize(width: moved.width + dragging.width, height: moved.height + dragging.height))
            Canvas { context, _ in
                draw(in: &context, view: view)
            }
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 4)
                .updating($dragging) { value, state, _ in state = value.translation }
                .onEnded { value in
                    moved.width += value.translation.width
                    moved.height += value.translation.height
                })
            .simultaneousGesture(MagnifyGesture()
                .updating($pinching) { value, state, _ in state = value.magnification }
                .onEnded { value in zoom = min(max(zoom * value.magnification, 0.3), 6) })
            .simultaneousGesture(SpatialTapGesture().onEnded { tap in
                if let node = view.node(at: tap.location, in: graph) { onOpen(node) }
            })
            .accessibilityLabel("Graph of \(graph.nodes.count) notes")
        }
        .overlay(alignment: .bottomTrailing) { zoomButtons }
        .overlay { if places.isEmpty { ProgressView() } }
        .background(Color(uiColor: .systemBackground))
        .clipped()
        .task(id: graph) {
            let wanted = graph
            let laid = await Task.detached(priority: .userInitiated) { wanted.layout() }.value
            guard !Task.isCancelled else { return }
            places = laid
        }
    }

    private var zoomButtons: some View {
        HStack(spacing: 0) {
            Button { withAnimation(.snappy) { zoom = max(zoom / 1.4, 0.3) } } label: { Image(systemName: "minus").frame(width: 38, height: 34) }
                .accessibilityLabel("Zoom out")
            Divider().frame(height: 18)
            Button { withAnimation(.snappy) { zoom = 1; moved = .zero } } label: { Image(systemName: "scope").frame(width: 38, height: 34) }
                .accessibilityLabel("Show the whole graph")
            Divider().frame(height: 18)
            Button { withAnimation(.snappy) { zoom = min(zoom * 1.4, 6) } } label: { Image(systemName: "plus").frame(width: 38, height: 34) }
                .accessibilityLabel("Zoom in")
        }
        .buttonStyle(.plain)
        .background(.bar, in: RoundedRectangle(cornerRadius: 8))
        .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Color.primary.opacity(0.12)))
        .padding(14)
    }

    private func draw(in context: inout GraphicsContext, view: Viewport) {
        let near = current.map { graph.neighbors(of: $0) } ?? []
        let visible = CGRect(origin: .zero, size: view.size).insetBy(dx: -40, dy: -40)

        for edge in graph.edges {
            guard let from = view.point(edge.a), let to = view.point(edge.b) else { continue }
            let lit = edge.a == current || edge.b == current
            var line = Path()
            line.move(to: from)
            line.addLine(to: to)
            context.stroke(line, with: .color(lit ? Vault.accent : Color.primary.opacity(0.18)), lineWidth: lit ? 1.8 : 1)
        }

        // Names are drawn for every dot when there is room, and always around the open note.
        let roomForNames = view.scale > 0.75 || graph.nodes.count <= 40
        for node in graph.nodes {
            guard let center = view.point(node.id), visible.contains(center) else { continue }
            let radius = view.radius(of: node)
            let dot = Path(ellipseIn: CGRect(x: center.x - radius, y: center.y - radius, width: radius * 2, height: radius * 2))
            let isCurrent = node.id == current
            if !node.exists {
                context.fill(dot, with: .color(Color(uiColor: .systemBackground)))
                context.stroke(dot, with: .color(Color.primary.opacity(0.4)), style: StrokeStyle(lineWidth: 1.2, dash: [3, 2]))
            } else if isCurrent || near.contains(node.id) {
                context.fill(dot, with: .color(Vault.accent))
            } else {
                context.fill(dot, with: .color(Color.primary.opacity(0.55)))
            }
            if isCurrent {
                let ring = Path(ellipseIn: CGRect(x: center.x - radius - 4, y: center.y - radius - 4, width: radius * 2 + 8, height: radius * 2 + 8))
                context.stroke(ring, with: .color(Vault.accent), lineWidth: 2)
            }
            if roomForNames || isCurrent || near.contains(node.id) {
                let name = Text(node.title)
                    .font(.system(size: 11, weight: isCurrent ? .bold : .regular))
                    .foregroundColor(node.exists ? .primary : .secondary)
                context.draw(name, at: CGPoint(x: center.x, y: center.y + radius + (isCurrent ? 6 : 3)), anchor: .top)
            }
        }
    }
}

/// How the graph's own measurements land on the screen.
private struct Viewport {
    let size: CGSize
    let places: [String: VaultGraph.Point]
    /// Screen points for one of the graph's.
    let scale: CGFloat
    private let middle: CGPoint

    init(size: CGSize, places: [String: VaultGraph.Point], zoom: CGFloat, moved: CGSize) {
        self.size = size
        self.places = places
        // At zoom 1 the whole graph fits, with room for names around the edge.
        let reach = places.values.map { max(abs($0.x), abs($0.y)) }.max() ?? 0
        let fit = min(size.width, size.height) / CGFloat(reach * 2 + 160)
        scale = min(max(fit, 0.05), 1.4) * zoom
        middle = CGPoint(x: size.width / 2 + moved.width, y: size.height / 2 + moved.height)
    }

    func point(_ id: String) -> CGPoint? {
        guard let place = places[id] else { return nil }
        return CGPoint(x: middle.x + CGFloat(place.x) * scale, y: middle.y + CGFloat(place.y) * scale)
    }

    /// Notes with more links are bigger dots.
    func radius(of node: VaultGraph.Node) -> CGFloat {
        let grown = 4 + min(CGFloat(Double(node.links).squareRoot()) * 2.2, 12)
        return grown * min(max(scale, 0.6), 1.6)
    }

    /// The dot under a finger: the nearest one within reach.
    func node(at location: CGPoint, in graph: VaultGraph) -> VaultGraph.Node? {
        var best: (node: VaultGraph.Node, distance: CGFloat)?
        for node in graph.nodes {
            guard let center = point(node.id) else { continue }
            let distance = hypot(center.x - location.x, center.y - location.y)
            if distance <= max(radius(of: node) + 10, 22), distance < best?.distance ?? .infinity { best = (node, distance) }
        }
        return best?.node
    }
}
