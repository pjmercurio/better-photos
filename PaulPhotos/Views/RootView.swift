import SwiftUI

/// Three full-screen pages side by side: the photo grid, then Collections, then a calendar.
struct RootView: View {
    @Environment(PhotoLibrary.self) private var library
    @State private var page: Int? = 0
    /// The collections opened, newest last.
    @State private var path: [PhotoCollection] = []
    /// A day picked in the calendar, for the photo grid to scroll to.
    @State private var jump: DateJump?
    /// The date picked from the Calendar pill. The calendar scrolls to it and rings it.
    @State private var calendarDate = Date.now
    @State private var hasPickedDate = false
    private var islandSide: IslandSide { .shared }

    var body: some View {
        Group {
            switch library.access {
            case .unknown:
                Color.page.ignoresSafeArea()
            case .denied:
                AccessDeniedView()
            case .granted:
                NavigationStack(path: $path) {
                    GeometryReader { proxy in
                        let insets = proxy.safeAreaInsets
                        // The pages ignore the safe area, so each one is the whole screen.
                        let screen = CGSize(
                            width: proxy.size.width + insets.leading + insets.trailing,
                            height: proxy.size.height + insets.top + insets.bottom
                        )
                        ScrollViewReader { reader in
                            ScrollView(.horizontal) {
                                HStack(spacing: 0) {
                                    AllPhotosView(safeArea: insets, jump: jump)
                                        .page(screen, insets, innerPadding: 0)
                                        .id(0)
                                    CollectionsView(safeArea: insets)
                                        .page(screen, insets, innerPadding: 14)
                                        .id(1)
                                    SharedAlbumsView(safeArea: insets)
                                        .page(screen, insets, innerPadding: 14)
                                        .id(3)
                                    CalendarPage(safeArea: insets, picked: hasPickedDate ? calendarDate : nil) { date in
                                        show(date)
                                    }
                                    .page(screen, insets, innerPadding: 16)
                                    .id(2)
                                }
                                .scrollTargetLayout()
                            }
                            .scrollPosition(id: $page)
                            .scrollTargetBehavior(.paging)
                            .scrollIndicators(.hidden)
                            .scrollBounceBehavior(.basedOnSize)
                            .ignoresSafeArea()
                            // Turning the phone changes how wide a page is, which would leave the
                            // pager stopped partway between two; put it back on the one it was on.
                            .onChange(of: screen.width) {
                                let current = page
                                Task { @MainActor in reader.scrollTo(current, anchor: .leading) }
                            }
                        }
                        .onChange(of: screen) { islandSide.update() }
                        .onChange(of: page, initial: true) { SideScroller.shared.pageChanged("page-\(page ?? 0)") }
                    }
                    .background(Color.page)
                    .toolbar(.hidden, for: .navigationBar)
                    .navigationDestination(for: PhotoCollection.self) { collection in
                        if collection.kind == .map {
                            MapCollectionView(collection: collection)
                        } else {
                            CollectionDetailView(collection: collection)
                        }
                    }
                }
                // Just photos: no clock, battery or signal anywhere in the app, albums included.
                .statusBarHidden()
                // Pulling down on the island's pill drops search out of it; ask the system to let
                // the app have that swipe before it takes it for Notification Center.
                .defersSystemGestures(on: .top)
                // Over every page, and over albums opened from Collections.
                .overlay {
                    GeometryReader { proxy in
                        let landscape = proxy.size.width > proxy.size.height
                        IslandSearch(
                                safeTop: proxy.safeAreaInsets.top,
                                // On its side, the pill stands up around the island instead.
                                sideways: landscape ? (islandSide.edge ?? .leading) : nil,
                                sideInset: max(proxy.safeAreaInsets.leading, proxy.safeAreaInsets.trailing),
                                pages: Self.pages,
                                // In a collection the pill names it, and searches only in it.
                                page: path.isEmpty ? page : nil,
                                showsSmartToggles: path.isEmpty && page == 1,
                                calendarDate: path.isEmpty && page == 2 ? Binding(
                                    get: { calendarDate },
                                    set: { calendarDate = $0; hasPickedDate = true }
                                ) : nil,
                                onShowDate: show,
                                onSelectPage: { picked in
                                    withAnimation(.smooth(duration: 0.45)) { page = picked }
                                },
                                collection: path.last
                            )
                    }
                }
            }
        }
        .font(.avenir(.body))
        .preferredColorScheme(.dark)
        .task { await library.start() }
    }
}

extension RootView {
    /// Pages back to the photo grid, scrolled to the photos nearest the date.
    private func show(_ date: Date) {
        jump = DateJump(date: date)
        withAnimation(.smooth(duration: 0.5)) { page = 0 }
    }

    static let pages = [
        IslandSearch.Page(id: 0, title: "All", symbol: "square.grid.3x3"),
        IslandSearch.Page(id: 1, title: "Collections", symbol: "rectangle.stack"),
        IslandSearch.Page(id: 3, title: "Shared", symbol: "person.2"),
        IslandSearch.Page(id: 2, title: "Calendar", symbol: "calendar"),
    ]
}

private extension View {
    /// A page of the pager: the whole screen. With the phone on its side, its content starts as far
    /// from the pills as they are from the phone's edges; `innerPadding` is the page's own margin
    /// at the sides, which counts towards that. Upright, nothing changes.
    func page(_ screen: CGSize, _ insets: EdgeInsets, innerPadding: CGFloat) -> some View {
        let clearance = IslandSearch.sideClearance(sideInset: max(insets.leading, insets.trailing))
        return padding(.horizontal, max(clearance - innerPadding, 0))
            .frame(width: screen.width, height: screen.height)
    }
}

private struct AccessDeniedView: View {
    var body: some View {
        ContentUnavailableView {
            Label("Photos Access Needed", systemImage: "photo.on.rectangle.angled")
        } description: {
            Text("Allow Paul Photos to see your photo library in Settings.")
        } actions: {
            Button("Open Settings") {
                if let url = URL(string: UIApplication.openSettingsURLString) {
                    UIApplication.shared.open(url)
                }
            }
            .buttonStyle(.borderedProminent)
        }
    }
}

extension Color {
    /// Behind the app's pages: a very dark blue-grey rather than pure black. (The photo viewer
    /// and editor stay black so photos look right.)
    static let page = Color(red: 0x12 / 255, green: 0x14 / 255, blue: 0x1E / 255)
}
