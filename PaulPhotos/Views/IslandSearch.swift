import SwiftUI

/// The Dynamic Island, stretched: a black capsule around it, wider on both sides, with a magnifying
/// glass in it. Tapping it drops a Liquid Glass search bar out of the island; results fill the screen
/// beneath.
///
/// Apps can't draw inside the island itself, so the capsule sits exactly behind it and the black
/// of the two runs together.
struct IslandSearch: View {
    @Environment(PhotoLibrary.self) private var library
    let safeTop: CGFloat
    /// With the phone on its side: which edge the island is on. The pill then stands up around it,
    /// with the right-hand control on top and the page's icon below.
    var sideways: HorizontalEdge? = nil
    /// With the phone on its side: the safe area at the island's edge.
    var sideInset: CGFloat = 0
    /// The pages the title can switch between.
    var pages: [Page] = []
    /// The page underneath, named on the left of the pill while search is closed. `nil` for none.
    var page: Int? = nil
    /// On Collections: an eye in place of the magnifier, for switching smart collections on and off.
    var showsSmartToggles = false
    /// On Calendar: a calendar icon in place of the magnifier, dropping down a date picker.
    var calendarDate: Binding<Date>? = nil
    /// "Show Photos" in the date picker.
    var onShowDate: (Date) -> Void = { _ in }
    /// Picking another page from the title's menu.
    var onSelectPage: (Int) -> Void = { _ in }
    /// Inside a collection: its name on the left of the pill (no menu), and search looks only in it.
    var collection: PhotoCollection? = nil

    struct Page: Identifiable {
        let id: Int
        let title: String
        let symbol: String
    }

    @State private var isOpen = false {
        didSet { SearchPresence.shared.isOpen = isOpen }
    }
    @State private var isPickingDate = false
    @State private var text = ""
    @State private var result: PhotoSearch.Result?
    @State private var isSearching = false
    @FocusState private var isFocused: Bool
    /// Kept after a label goes, so it can fade while the pill shrinks over it.
    @State private var shownLabel = ""
    /// How wide the title and its chevron are, so the pill fits each page's name.
    @State private var labelSize: CGFloat = 0

    /// The island's size on every iPhone that has one.
    static let islandSize = CGSize(width: 126, height: 37)
    /// How much wider the capsule is on each side.
    /// Kept narrow enough to clear the signal and battery icons beside the island.
    private static let extensionWidth: CGFloat = 36
    /// Space between the title and the rounded end of the pill.
    private static let labelInset: CGFloat = 15

    /// The island sits 48 pt above the bottom of the safe area on every model so far. Without one,
    /// the capsule just floats at the top of the screen.
    static func islandTop(safeTop: CGFloat) -> CGFloat {
        let hasIsland = UIDevice.current.userInterfaceIdiom == .phone && safeTop >= 59
        return hasIsland ? safeTop - 48 : max(safeTop, 20) + 4
    }
    private var islandTop: CGFloat { Self.islandTop(safeTop: safeTop) }

    /// With the phone on its side (`sideInset` is the safe area at the island's edge): how far in
    /// from each side content starts, so the gap from the pill to the content matches the gap
    /// from the phone's edge to the pill. Upright, nothing.
    static func sideClearance(sideInset: CGFloat) -> CGFloat {
        guard sideInset > 0 else { return 0 }
        let edgeGap = islandTop(safeTop: sideInset) - 1
        return edgeGap + islandSize.height + 2 + edgeGap
    }
    private var barTop: CGFloat { sideways != nil ? 12 : islandTop + Self.islandSize.height + 10 }
    /// How far the top and bottom of the standing pill reach past the island.
    private static let sideExtension: CGFloat = 40
    private static let barHeight: CGFloat = 48


    var body: some View {
        ZStack(alignment: .top) {
            // Until there's something to show, the bar floats right over whatever's underneath.
            if isOpen, result != nil {
                backdrop
                    .transition(.opacity)
            }

            if let sideways {
                // Upright the island sits `safeTop - 48` below the top; on its side, the same
                // distance in from the edge.
                let edgeInset = Self.islandTop(safeTop: sideInset) - 1
                sidewaysIsland(sideways)
                    .padding(sideways == .leading ? .leading : .trailing, edgeInset)
                    .frame(
                        maxWidth: .infinity, maxHeight: .infinity,
                        alignment: sideways == .leading ? .leading : .trailing
                    )
                // Its twin on the other side, for scrolling.
                if !isOpen {
                    SideScrollPill()
                        .padding(sideways == .leading ? .trailing : .leading, edgeInset)
                        .frame(
                            maxWidth: .infinity, maxHeight: .infinity,
                            alignment: sideways == .leading ? .trailing : .leading
                        )
                        .transition(.opacity)
                }
            } else {
                island
                    .padding(.top, islandTop - 1)
            }

            if isOpen {
                searchBar
                    .padding(.top, barTop)
                    .padding(.horizontal, sideways != nil ? sideInset + 10 : 14)
                    .transition(
                        .scale(scale: 0.35, anchor: .top)
                            .combined(with: .opacity)
                            .combined(with: .offset(y: -20))
                    )
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .ignoresSafeArea()
        .task(id: searchKey) { await search() }
    }

    // MARK: The island

    private var island: some View {
        HStack(spacing: 0) {
            titleMenu
                .frame(width: extensionWidth, alignment: .leading)
            if let calendarDate, !isOpen {
                Button(action: toggle) {
                    Color.clear.frame(width: Self.islandSize.width).contentShape(Rectangle())
                }
                .buttonStyle(IslandPress())
                .accessibilityLabel("Search")
                Button { isPickingDate = true } label: {
                    trailingIcon("calendar")
                }
                .buttonStyle(IslandPress())
                .accessibilityLabel("Go to a date")
                .popover(isPresented: $isPickingDate, arrowEdge: .top) {
                    DateDropdown(date: calendarDate) { date in
                        isPickingDate = false
                        onShowDate(date)
                    }
                    .presentationCompactAdaptation(.popover)
                }
            } else if showsSmartToggles, !isOpen {
                // The island itself still opens search.
                Button(action: toggle) {
                    Color.clear.frame(width: Self.islandSize.width).contentShape(Rectangle())
                }
                .buttonStyle(IslandPress())
                .accessibilityLabel("Search")
                SmartCollectionsMenu(width: extensionWidth)
            } else {
                // The island itself: tapping it opens search too.
                Button(action: toggle) {
                    Color.clear.frame(width: Self.islandSize.width).contentShape(Rectangle())
                }
                .buttonStyle(IslandPress())
                .accessibilityLabel(isOpen ? "Close search" : "Search")
                HStack(spacing: 0) {
                    Spacer(minLength: 0)
                    if showsJump {
                        Button {
                            GridDate.shared.jumpToNewest()
                        } label: {
                            Image(systemName: "arrow.down.to.line")
                                .font(.system(size: 15, weight: .bold))
                                .foregroundStyle(.white)
                                .frame(width: Self.jumpWidth)
                                .frame(maxHeight: .infinity)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(IslandPress())
                        .accessibilityLabel("Jump to newest photos")
                        .transition(.scale(scale: 0.4).combined(with: .opacity))
                    }
                    Button(action: toggle) {
                        Image(systemName: isOpen ? "xmark" : "magnifyingglass")
                            .font(.system(size: 16, weight: .bold))
                            .foregroundStyle(.white)
                            .contentTransition(.symbolEffect(.replace))
                            .frame(width: 22)
                            .padding(.leading, 4)
                            .padding(.trailing, 11)
                            .frame(maxHeight: .infinity)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(IslandPress())
                    .accessibilityLabel(isOpen ? "Close search" : "Search")
                }
                .frame(width: extensionWidth)
                .sensoryFeedback(.impact(weight: .light), trigger: GridDate.shared.jumpRequests)
            }
        }
        // A point taller than the island all round, so none of it peeks out from behind.
        .frame(width: Self.islandSize.width + extensionWidth * 2, height: Self.islandSize.height + 2)
        .background(.black, in: Capsule())
        .clipShape(Capsule())
        .animation(.spring(duration: 0.45, bounce: 0.2), value: extensionWidth)
        .animation(.spring(duration: 0.4, bounce: 0.25), value: showsJump)
        // Pull the pill down to drop the search bar out of it; push it back up to put it away.
        .highPriorityGesture(verticalSwipe)
        .onChange(of: label, initial: true) { _, name in
            if let name { withAnimation(.snappy(duration: 0.25)) { shownLabel = name } }
        }
    }

    // MARK: The island, sideways

    private func sidewaysIsland(_ edge: HorizontalEdge) -> some View {
        VStack(spacing: 0) {
            sidewaysTop(edge)
                .frame(height: Self.sideExtension)
            // The island itself: tapping it opens search too.
            Button(action: toggle) {
                Color.clear.frame(height: Self.islandSize.width).frame(maxWidth: .infinity).contentShape(Rectangle())
            }
            .buttonStyle(IslandPress())
            .accessibilityLabel(isOpen ? "Close search" : "Search")
            sidewaysPageIcon
                .frame(height: Self.sideExtension)
        }
        .frame(width: Self.islandSize.height + 2, height: Self.islandSize.width + Self.sideExtension * 2)
        .background(.black, in: Capsule())
        .clipShape(Capsule())
    }

    /// Above the island: whatever sits on the right of the pill upright.
    @ViewBuilder private func sidewaysTop(_ edge: HorizontalEdge) -> some View {
        if let calendarDate, !isOpen {
            Button { isPickingDate = true } label: { Self.sidewaysIcon("calendar") }
                .buttonStyle(IslandPress())
                .accessibilityLabel("Go to a date")
                .popover(isPresented: $isPickingDate, arrowEdge: edge == .leading ? .leading : .trailing) {
                    DateDropdown(date: calendarDate) { date in
                        isPickingDate = false
                        onShowDate(date)
                    }
                    .presentationCompactAdaptation(.popover)
                }
        } else if showsSmartToggles, !isOpen {
            SmartCollectionsMenu(width: extensionWidth, sideways: true)
        } else {
            Button(action: toggle) { Self.sidewaysIcon(isOpen ? "xmark" : "magnifyingglass") }
                .buttonStyle(IslandPress())
                .accessibilityLabel(isOpen ? "Close search" : "Search")
        }
    }

    /// Below the island: the page's icon, with the menu of the others; inside a collection, just
    /// an icon for it.
    @ViewBuilder private var sidewaysPageIcon: some View {
        if collection != nil {
            Self.sidewaysIcon("rectangle.stack")
                .opacity(0.55)
                .allowsHitTesting(false)
        } else {
            Menu {
                Picker("View", selection: Binding(get: { page ?? -1 }, set: { onSelectPage($0) })) {
                    ForEach(pages) { item in
                        Label(item.title, systemImage: item.symbol).tag(item.id)
                    }
                }
                .pickerStyle(.inline)
            } label: {
                Self.sidewaysIcon(pages.first { $0.id == page }?.symbol ?? "square.grid.3x3")
            }
            .menuOrder(.fixed)
            .accessibilityLabel("\(pages.first { $0.id == page }?.title ?? ""), switch view")
        }
    }

    fileprivate static func sidewaysIcon(_ symbol: String) -> some View {
        Image(systemName: symbol)
            .font(.system(size: 15, weight: .bold))
            .foregroundStyle(.white)
            .contentTransition(.symbolEffect(.replace))
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .contentShape(Rectangle())
    }

    /// The icon at the right-hand end of the pill.
    private func trailingIcon(_ symbol: String) -> some View {
        Self.trailingIcon(symbol, width: extensionWidth)
    }

    fileprivate static func trailingIcon(_ symbol: String, width extensionWidth: CGFloat) -> some View {
        Image(systemName: symbol)
            .font(.system(size: 16, weight: .bold))
            .foregroundStyle(.white)
            .contentTransition(.symbolEffect(.replace))
            // The same distance in from the rounded end however wide the pill is.
            .frame(width: 22)
            .padding(.trailing, 11)
            .frame(width: extensionWidth, alignment: .trailing)
            .frame(maxHeight: .infinity)
            .contentShape(Rectangle())
    }

    /// The page's name, with a menu of the others under it. Inside a collection, just its name.
    @ViewBuilder private var titleMenu: some View {
        if collection != nil {
            titleText(chevron: false)
                .opacity(label == nil ? 0 : 1)
                .blur(radius: label == nil ? 4 : 0)
                .animation(.easeOut(duration: label == nil ? 0.15 : 0.3).delay(label == nil ? 0 : 0.12), value: label)
                .allowsHitTesting(false)
                .accessibilityAddTraits(.isHeader)
        } else {
            pageMenu
        }
    }

    private func titleText(chevron: Bool) -> some View {
        HStack(spacing: 3) {
            Text(shownLabel)
                .font(.avenir(size: 14, weight: .semibold).monospacedDigit())
                .lineLimit(1)
                .contentTransition(.numericText())
            if chevron {
                Image(systemName: "chevron.down")
                    .font(.system(size: 8, weight: .heavy))
                    .opacity(0.55)
            }
        }
        .foregroundStyle(.white)
        .fixedSize()
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { labelSize = $0 }
        .padding(.leading, Self.labelInset)
        .frame(maxHeight: .infinity)
        .frame(width: max(extensionWidth, 1), alignment: .leading)
        .contentShape(Rectangle())
    }

    private var pageMenu: some View {
        Menu {
            Picker("View", selection: Binding(get: { page ?? -1 }, set: { onSelectPage($0) })) {
                ForEach(pages) { item in
                    Label(item.title, systemImage: item.symbol).tag(item.id)
                }
            }
            .pickerStyle(.inline)
        } label: {
            titleText(chevron: true)
        }
        .menuOrder(.fixed)
        .opacity(label == nil ? 0 : 1)
        .blur(radius: label == nil ? 4 : 0)
        .animation(.easeOut(duration: label == nil ? 0.15 : 0.3).delay(label == nil ? 0 : 0.12), value: label)
        .allowsHitTesting(label != nil)
        .accessibilityLabel("\(shownLabel), switch view")
    }

    private var extensionWidth: CGFloat {
        guard label != nil else { return Self.extensionWidth }
        // Just clear of the island, and room on the right for the down arrow too when it shows.
        let right: CGFloat = showsJump ? Self.jumpWidth + 4 + 22 + 11 : 0
        return max(Self.extensionWidth, Self.labelInset + labelSize + 3, right)
    }

    /// On the main grid, a couple of screens up from the newest photos: a down arrow beside the
    /// magnifier goes back to them.
    private var showsJump: Bool {
        page == 0 && collection == nil && !isOpen && GridDate.shared.isFar
    }
    private static let jumpWidth: CGFloat = 28

    /// The page's name, unless searching.
    private var label: String? {
        guard !isOpen else { return nil }
        if let collection { return collection.shortTitle ?? collection.title }
        guard let page else { return nil }
        // Scrolled back through the grid: when those photos were taken.
        if page == 0, let date = GridDate.shared.text { return date }
        return pages.first { $0.id == page }?.title
    }

    /// Down opens search, up puts it away — on the pill or on the bar itself.
    private var verticalSwipe: some Gesture {
        DragGesture(minimumDistance: 12).onEnded { value in
            let down = value.translation.height
            guard abs(down) > abs(value.translation.width) else { return }
            if down > 20, !isOpen { toggle() } else if down < -20, isOpen { toggle() }
        }
    }

    private func toggle() {
        withAnimation(.spring(duration: 0.4, bounce: 0.25)) {
            isOpen.toggle()
        }
        if isOpen {
            isFocused = true
        } else {
            isFocused = false
            text = ""
            result = nil
        }
    }

    // MARK: The bar

    private var searchBar: some View {
        HStack(spacing: 10) {
            Image(systemName: "magnifyingglass")
                .foregroundStyle(.white.opacity(0.7))
            TextField("", text: $text, prompt: Text(collection.map { "Search \($0.shortTitle ?? $0.title)" } ?? "Try 2024, Summer, Dogs, Sunset").foregroundStyle(.white.opacity(0.45)))
                .font(.avenir(.body))
                .foregroundStyle(.white)
                .tint(.white)
                .focused($isFocused)
                .submitLabel(.search)
                .autocorrectionDisabled()
                .textInputAutocapitalization(.never)
            if isSearching {
                ProgressView().controlSize(.small).tint(.white)
            } else if !text.isEmpty {
                Button {
                    text = ""
                    isFocused = true
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(.white.opacity(0.6))
                }
                .accessibilityLabel("Clear")
            }
        }
        .padding(.horizontal, 16)
        .frame(height: Self.barHeight)
        // A dark wash inside the glass, so it stands out from busy photos underneath.
        .background(.black.opacity(0.35), in: Capsule())
        .glass(in: Capsule())
        .environment(\.colorScheme, .dark)
        .contentShape(Capsule())
        .highPriorityGesture(verticalSwipe)
    }

    // MARK: Results

    @ViewBuilder private var backdrop: some View {
        let contentTop = barTop + Self.barHeight + 12
        ZStack(alignment: .top) {
            Color.page
                .ignoresSafeArea()
                .onTapGesture { isFocused = false }

            if let result {
                if result.assets.isEmpty {
                    VStack(spacing: 8) {
                        Image(systemName: "magnifyingglass")
                            .font(.largeTitle)
                            .foregroundStyle(.white.opacity(0.4))
                        Text("No photos for “\(text)”\(collection.map { " in \($0.title)" } ?? "")")
                            .font(.avenir(.headline, weight: .semibold))
                        if library.subjectsStatus != nil {
                            Text("Still learning what's in your photos, so try again in a bit.")
                                .font(.avenir(.footnote))
                                .foregroundStyle(.white.opacity(0.6))
                                .multilineTextAlignment(.center)
                        }
                    }
                    .padding(.horizontal, 40)
                    .padding(.top, contentTop + 80)
                } else {
                    PhotoGridScroll(assets: result.assets, topMargin: contentTop + 28)
                        .scrollDismissesKeyboard(.immediately)
                        .id(result.summary)
                        .ignoresSafeArea()
                        .overlay(alignment: .top) {
                            resultHeader(result)
                                .padding(.top, contentTop)
                        }
                }
            }
        }
        .foregroundStyle(.white)
    }

    private func resultHeader(_ result: PhotoSearch.Result) -> some View {
        HStack {
            Text(result.summary.capitalizedFirst)
                .font(.avenir(.subheadline, weight: .semibold))
            Spacer()
            Text("\(result.assets.count) \(result.assets.count == 1 ? "item" : "items")")
                .font(.avenir(.subheadline))
                .foregroundStyle(.white.opacity(0.6))
        }
        .padding(.horizontal, 18)
        .frame(height: 24)
        .allowsHitTesting(false)
    }


    // MARK: Searching

    /// Searches again when the text changes, or once the scan has finished learning. (Not after every
    /// batch it learns: those come so often that the search would keep restarting and never land.)
    private var searchKey: String { "\(text)|\(library.subjectsStatus == nil)|\(library.collections.count)|\(collection?.id ?? "")" }

    private func search() async {
        let query = text.trimmingCharacters(in: .whitespaces)
        guard !query.isEmpty, let all = library.allAssets else {
            result = nil
            isSearching = false
            return
        }
        // Wait for a pause in typing.
        try? await Task.sleep(for: .milliseconds(250))
        guard !Task.isCancelled else { return }
        isSearching = true
        let input = PhotoSearch.Input(
            text: query, all: all, albums: library.collections, subjects: library.subjects, scope: collection?.assets
        )
        let found = await Task.detached(priority: .userInitiated) { PhotoSearch.run(input) }.value
        guard !Task.isCancelled else { return }
        withAnimation(.easeOut(duration: 0.15)) { result = found }
        isSearching = false
    }
}

/// The Calendar pill's drop-down: spin to a date (the calendar follows along), then jump to its photos.
private struct DateDropdown: View {
    @Binding var date: Date
    let onShowPhotos: (Date) -> Void

    var body: some View {
        VStack(spacing: 4) {
            DatePicker("Date", selection: $date, in: ...Date.now, displayedComponents: .date)
                .datePickerStyle(.wheel)
                .labelsHidden()
                .frame(width: 300)
            HStack(spacing: 10) {
                Button("Today") {
                    withAnimation { date = .now }
                }
                .buttonStyle(.bordered)
                .tint(.blue)
                Button {
                    onShowPhotos(date)
                } label: {
                    Label("Show Photos", systemImage: "photo.on.rectangle")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
            }
            .font(.avenir(size: 15, weight: .semibold))
            .tint(Color(red: 1, green: 0.27, blue: 0.23))
            .controlSize(.large)
            .padding(.horizontal, 16)
            .padding(.bottom, 16)
        }
        .environment(\.colorScheme, .dark)
    }
}

/// The island gives a little when pressed, like the real one.
struct IslandPress: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.96 : 1)
            .animation(.spring(duration: 0.25, bounce: 0.4), value: configuration.isPressed)
    }
}


private extension String {
    var capitalizedFirst: String { prefix(1).uppercased() + dropFirst() }
}

/// Whether the island's search bar is down, for controls elsewhere that sit where it drops.
@Observable
final class SearchPresence {
    static let shared = SearchPresence()
    var isOpen = false
}

/// Keeping popovers out from under the island's pill.
enum IslandClearance {
    /// Where the pill ends, on screen.
    static var pillBottom: CGFloat {
        let window = UIApplication.shared.connectedScenes
            .compactMap { ($0 as? UIWindowScene)?.keyWindow }
            .first
        // On its side, the pill stands at the edge, not across the top.
        if let window, window.bounds.width > window.bounds.height { return 0 }
        let safeTop = window?.safeAreaInsets.top ?? 0
        return IslandSearch.islandTop(safeTop: safeTop) + IslandSearch.islandSize.height + 6
    }

    /// Which edge a popover's arrow goes on: at the bottom (opening upwards) when a card about
    /// `height` tall fits between the pill and `anchor` (in global coordinates). When it fits on
    /// neither side, whichever side has more room, where the card scrolls.
    static func arrowEdge(below anchor: CGRect, height: CGFloat) -> Edge {
        let above = anchor.minY - 20 - pillBottom
        if above >= height { return .bottom }
        let screen = UIApplication.shared.connectedScenes
            .compactMap { ($0 as? UIWindowScene)?.screen.bounds.height }.first ?? 874
        let below = screen - anchor.maxY - 20
        return below >= height || below > above ? .top : .bottom
    }
}


/// Which smart collections show on the Collections page. Stays open while you toggle several.
///
/// A view of its own so it only redraws when the toggles or the pill's width change: the pill
/// redraws often (the scan's progress, search), and each redraw would rebuild the open menu and
/// jump its list back to the top.
private struct SmartCollectionsMenu: View {
    @Environment(PhotoLibrary.self) private var library
    let width: CGFloat
    var sideways = false

    var body: some View {
        Menu {
            Section("Smart Collections") {
                ForEach(SmartCollection.allCases) { smart in
                    Toggle(isOn: Binding(
                        get: { library.enabledSmart.contains(smart) },
                        set: { on in withAnimation(.smooth(duration: 0.35)) { library.setSmart(smart, enabled: on) } }
                    )) {
                        Label(smart.title, systemImage: smart.symbol)
                    }
                }
            }
        } label: {
            if sideways {
                IslandSearch.sidewaysIcon("eye")
            } else {
                IslandSearch.trailingIcon("eye", width: width)
            }
        }
        .menuActionDismissBehavior(.disabled)
        .accessibilityLabel("Smart collections")
    }
}

#if DEBUG
#Preview("Title pill") {
    VStack(spacing: 0) {
        IslandSearch(
            safeTop: EdgeInsets.previewPhone.top,
            pages: [
                .init(id: 0, title: "All", symbol: "square.grid.3x3"),
                .init(id: 1, title: "Collections", symbol: "rectangle.stack"),
                .init(id: 3, title: "Shared", symbol: "person.2"),
                .init(id: 2, title: "Calendar", symbol: "calendar"),
            ],
            page: 1,
            showsSmartToggles: true
        )
        Spacer()
    }
    .frame(maxWidth: .infinity, maxHeight: .infinity)
    .background(Color.page)
    .environment(PhotoLibrary.preview())
    .preferredColorScheme(.dark)
}

#Preview("Title pill in a trip") {
    VStack(spacing: 0) {
        IslandSearch(safeTop: EdgeInsets.previewPhone.top, collection: PreviewSamples.trips[0])
        Spacer()
    }
    .frame(maxWidth: .infinity, maxHeight: .infinity)
    .background(Color.page)
    .environment(PhotoLibrary.preview())
    .preferredColorScheme(.dark)
}
#endif
