import SwiftUI

// The three ways the browser shows its tabs: a strip along the top, a list down the side, and
// a tree down the side where a tab opened from another sits under it.

/// A site's own icon, with its first letter standing in until (or unless) the icon arrives.
struct FaviconView: View {
    let address: String
    var size: CGFloat = 16

    private var iconURL: URL? {
        guard let url = URL(string: address), let scheme = url.scheme, let host = url.host, scheme.hasPrefix("http") else { return nil }
        // Asked of the site itself, so no one else learns which sites are open.
        return URL(string: "\(scheme)://\(host)/favicon.ico")
    }

    private var monogram: some View {
        let letter = AddressResolver.domain(of: address).first.map { String($0).uppercased() } ?? "•"
        return Text(letter)
            .font(.system(size: size * 0.62, weight: .bold, design: .rounded))
            .foregroundStyle(.secondary)
            .frame(width: size, height: size)
            .background(Color.secondary.opacity(0.14), in: RoundedRectangle(cornerRadius: size * 0.25))
    }

    var body: some View {
        if let iconURL {
            AsyncImage(url: iconURL) { phase in
                if let image = phase.image {
                    image.resizable().scaledToFit().frame(width: size, height: size)
                        .clipShape(RoundedRectangle(cornerRadius: size * 0.2))
                } else {
                    monogram
                }
            }
        } else {
            monogram
        }
    }
}

/// The actions every tab offers on a long press, whichever layout it is shown in.
private struct TabMenu: View {
    let row: BrowserTabRow
    let isTree: Bool
    @ObservedObject var controller: BrowserController

    var body: some View {
        let tab = row.tab
        Button { controller.openTab(parent: isTree ? tab.id : nil) } label: {
            Label(isTree ? "New Tab Under This One" : "New Tab", systemImage: "plus")
        }
        Button { controller.openTab(tab.url, parent: tab.parentID) } label: { Label("Duplicate", systemImage: "plus.square.on.square") }
            .disabled(tab.url.isEmpty)
        Button { controller.store.state.togglePinned(tab.id) } label: {
            Label(tab.isPinned ? "Unpin" : "Pin", systemImage: tab.isPinned ? "pin.slash" : "pin")
        }
        if isTree {
            Divider()
            Button { controller.store.state.indentTab(tab.id) } label: { Label("Move Under the Tab Above", systemImage: "increase.indent") }
                .disabled(tab.isPinned)
            Button { controller.store.state.outdentTab(tab.id) } label: { Label("Move Out a Level", systemImage: "decrease.indent") }
                .disabled(tab.parentID == nil)
            if row.hasChildren {
                Button { controller.store.state.toggleCollapsed(tab.id) } label: {
                    Label(tab.isCollapsed ? "Unfold" : "Fold", systemImage: tab.isCollapsed ? "chevron.down" : "chevron.right")
                }
            }
        }
        Divider()
        Button(role: .destructive) { controller.closeTab(tab.id) } label: { Label("Close Tab", systemImage: "xmark") }
        if isTree, row.hasChildren {
            Button(role: .destructive) { controller.closeTree(tab.id) } label: { Label("Close Tab and Tabs Under It", systemImage: "xmark.square") }
        }
        Button(role: .destructive) { controller.closeOtherTabs(keeping: tab.id) } label: { Label("Close Other Tabs", systemImage: "xmark.circle") }
    }
}

/// The outline a tab is drawn with, as chosen in settings.
private struct TabOutline: InsettableShape {
    var shape: BrowserTabShape
    var inset: CGFloat = 0

    func path(in rect: CGRect) -> Path {
        let box = rect.insetBy(dx: inset, dy: inset)
        switch shape {
        case .rounded: return Path(roundedRect: box, cornerRadius: 9, style: .continuous)
        case .pill: return Path(roundedRect: box, cornerRadius: box.height / 2, style: .continuous)
        case .square: return Path(roundedRect: box, cornerRadius: 2)
        }
    }

    func inset(by amount: CGFloat) -> TabOutline {
        TabOutline(shape: shape, inset: inset + amount)
    }
}

// MARK: - Tabs along the top

struct BrowserTabStrip: View {
    @ObservedObject var controller: BrowserController
    @ObservedObject var store: BrowserStore
    let palette: BrowserPalette

    var body: some View {
        let settings = store.state.settings
        let compact = settings.density == .compact
        ScrollViewReader { scroller in
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    ForEach(store.state.visibleRows(tree: false)) { row in
                        chip(row, settings: settings, compact: compact)
                            .id(row.id)
                    }
                    Button { controller.openTab() } label: {
                        BrowserIcon(.newTab, size: 16).frame(width: 30, height: compact ? 26 : 32)
                    }
                    .accessibilityLabel("New Tab")
                }
                .padding(.horizontal, 8)
                .padding(.vertical, compact ? 3 : 5)
            }
            .onChange(of: store.state.selectedTabID) { _, selected in
                guard let selected else { return }
                withAnimation(.snappy) { scroller.scrollTo(selected, anchor: .center) }
            }
        }
        .background(palette.toolbar)
        .foregroundStyle(palette.onToolbar)
    }

    private func chip(_ row: BrowserTabRow, settings: BrowserSettings, compact: Bool) -> some View {
        let tab = row.tab
        let selected = tab.id == store.state.selectedTabID
        return HStack(spacing: 6) {
            if settings.showFavicons { FaviconView(address: tab.url, size: 14) }
            if !tab.isPinned {
                Text(tab.displayTitle)
                    .font(.system(size: compact ? 12 : 13, weight: selected ? .semibold : .regular))
                    .lineLimit(1)
                    .frame(maxWidth: 150, alignment: .leading)
                Button { controller.closeTab(tab.id) } label: {
                    Image(systemName: "xmark").font(.system(size: 9, weight: .bold)).frame(width: 18, height: 18)
                }
                .buttonStyle(.plain)
                .foregroundStyle(.secondary)
                .accessibilityLabel("Close \(tab.displayTitle)")
            }
        }
        .padding(.leading, 9)
        .padding(.trailing, tab.isPinned ? 9 : 4)
        .frame(height: compact ? 26 : 32)
        .background(selected ? palette.activeTab : Color.primary.opacity(0.05), in: TabOutline(shape: settings.tabShape))
        .overlay(TabOutline(shape: settings.tabShape).strokeBorder(selected ? palette.accent.opacity(0.55) : .clear, lineWidth: 1.5))
        .foregroundStyle(selected ? Color.primary : palette.onToolbar)
        .contentShape(Rectangle())
        .onTapGesture { controller.select(tab.id) }
        .contextMenu { TabMenu(row: row, isTree: false, controller: controller) }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(selected ? [.isButton, .isSelected] : .isButton)
    }
}

// MARK: - Tabs down the side (flat or tree)

/// The lines that show which tab a tab belongs under.
private struct TreeGuide: Shape {
    /// A line passes straight through this cell, on its way to a tab further down.
    var passesThrough: Bool
    /// This row hangs off the line here.
    var branchesHere: Bool
    /// The line ends at this row.
    var endsHere: Bool

    func path(in rect: CGRect) -> Path {
        var path = Path()
        if passesThrough {
            path.move(to: CGPoint(x: rect.midX, y: rect.minY))
            path.addLine(to: CGPoint(x: rect.midX, y: rect.maxY))
        }
        if branchesHere {
            path.move(to: CGPoint(x: rect.midX, y: rect.minY))
            path.addLine(to: CGPoint(x: rect.midX, y: endsHere ? rect.midY : rect.maxY))
            path.move(to: CGPoint(x: rect.midX, y: rect.midY))
            path.addLine(to: CGPoint(x: rect.maxX, y: rect.midY))
        }
        return path
    }
}

struct BrowserTabList: View {
    @ObservedObject var controller: BrowserController
    @ObservedObject var store: BrowserStore
    let palette: BrowserPalette

    private let indent: CGFloat = 14

    var body: some View {
        let settings = store.state.settings
        let isTree = settings.tabLayout == .tree
        let rowHeight: CGFloat = settings.density == .compact ? 28 : 36
        VStack(spacing: 0) {
            ScrollViewReader { scroller in
                ScrollView {
                    LazyVStack(spacing: 2) {
                        ForEach(store.state.visibleRows(tree: isTree)) { row in
                            tabRow(row, settings: settings, isTree: isTree, height: rowHeight)
                                .id(row.id)
                        }
                    }
                    .padding(6)
                }
                .onChange(of: store.state.selectedTabID) { _, selected in
                    guard let selected else { return }
                    withAnimation(.snappy) { scroller.scrollTo(selected) }
                }
            }
            Divider()
            Button { controller.openTab() } label: {
                HStack(spacing: 8) {
                    BrowserIcon(.newTab, size: 15)
                    Text("New Tab").font(.system(size: 13, weight: .medium))
                    Spacer()
                }
                .padding(.horizontal, 12)
                .frame(height: 38)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
        .frame(width: settings.clampedTabListWidth)
        .background(palette.toolbar)
        .foregroundStyle(palette.onToolbar)
    }

    private func tabRow(_ row: BrowserTabRow, settings: BrowserSettings, isTree: Bool, height: CGFloat) -> some View {
        let tab = row.tab
        let selected = tab.id == store.state.selectedTabID
        return HStack(spacing: 0) {
            if isTree, row.depth > 0 { guides(for: row, style: settings.treeGuide, height: height) }

            HStack(spacing: 6) {
                if isTree {
                    // A fold arrow for tabs that have others under them; the same space left
                    // empty otherwise, so titles line up.
                    Button { store.state.toggleCollapsed(tab.id) } label: {
                        Image(systemName: tab.isCollapsed ? "chevron.right" : "chevron.down")
                            .font(.system(size: 9, weight: .bold))
                            .frame(width: 14, height: height)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .opacity(row.hasChildren ? 0.7 : 0)
                    .disabled(!row.hasChildren)
                    .accessibilityLabel(tab.isCollapsed ? "Unfold" : "Fold")
                }
                if settings.showFavicons { FaviconView(address: tab.url, size: 15) }
                if tab.isPinned { Image(systemName: "pin.fill").font(.system(size: 9)).foregroundStyle(.secondary) }
                Text(tab.displayTitle)
                    .font(.system(size: settings.density == .compact ? 12 : 13, weight: selected ? .semibold : .regular))
                    .lineLimit(1)
                Spacer(minLength: 2)
                if row.hiddenCount > 0 {
                    Text("\(row.hiddenCount)")
                        .font(.system(size: 10, weight: .bold))
                        .padding(.horizontal, 5)
                        .padding(.vertical, 1)
                        .background(Color.primary.opacity(0.12), in: Capsule())
                        .accessibilityLabel("\(row.hiddenCount) tabs folded away")
                }
                Button { controller.closeTab(tab.id) } label: {
                    Image(systemName: "xmark").font(.system(size: 9, weight: .bold)).frame(width: 20, height: 20)
                }
                .buttonStyle(.plain)
                .foregroundStyle(.secondary)
                .accessibilityLabel("Close \(tab.displayTitle)")
            }
            .padding(.leading, isTree ? 2 : 8)
            .padding(.trailing, 3)
            .frame(height: height)
            .background(selected ? palette.activeTab : .clear, in: TabOutline(shape: settings.tabShape))
            .overlay(TabOutline(shape: settings.tabShape).strokeBorder(selected ? palette.accent.opacity(0.55) : .clear, lineWidth: 1.5))
            .foregroundStyle(selected ? Color.primary : palette.onToolbar)
        }
        .contentShape(Rectangle())
        .onTapGesture { controller.select(tab.id) }
        .contextMenu { TabMenu(row: row, isTree: isTree, controller: controller) }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(selected ? [.isButton, .isSelected] : .isButton)
    }

    /// One narrow cell per level above the row. The last cell is where the row hangs off its
    /// parent's line; the ones before it carry lines down to tabs further on.
    @ViewBuilder
    private func guides(for row: BrowserTabRow, style: BrowserTreeGuide, height: CGFloat) -> some View {
        ForEach(0..<row.depth, id: \.self) { level in
            let isOwnLevel = level == row.depth - 1
            // The line at this level belongs to the ancestor one step deeper on the way to this
            // row: it carries on if that ancestor has tabs after it.
            let passes = !isOwnLevel && level + 1 < row.ancestorContinues.count && row.ancestorContinues[level + 1]
            if style == .indentOnly {
                Color.clear.frame(width: indent, height: height)
            } else {
                TreeGuide(passesThrough: passes, branchesHere: isOwnLevel, endsHere: row.isLastChild)
                    .stroke(Color.secondary.opacity(0.45),
                            style: StrokeStyle(lineWidth: style == .dots ? 1.5 : 1, lineCap: .round, dash: style == .dots ? [0.5, 3.5] : []))
                    .frame(width: indent, height: height + 2) // +2 bridges the gap between rows
            }
        }
    }
}
