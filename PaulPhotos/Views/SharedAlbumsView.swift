import SwiftUI

/// iCloud Shared Albums, laid out like Collections: two to a row, wide tiles.
struct SharedAlbumsView: View {
    @Environment(PhotoLibrary.self) private var library
    let safeArea: EdgeInsets
    @State private var slinky = SlinkyScroll()
    @Environment(\.verticalSizeClass) private var verticalSizeClass

    private static let spacing: CGFloat = 14

    /// Two across, or three with the phone on its side.
    private var columns: [GridItem] {
        Array(repeating: GridItem(.flexible(), spacing: Self.spacing, alignment: .top), count: verticalSizeClass == .compact ? 3 : 2)
    }

    var body: some View {
        Group {
            if let albums = library.sharedAlbums {
                if albums.isEmpty {
                    ContentUnavailableView(
                        "No Shared Albums",
                        systemImage: "person.2",
                        description: Text("Albums you share or are invited to in Photos show up here.")
                    )
                } else {
                    ScrollView {
                        LazyVGrid(columns: columns, spacing: Self.spacing) {
                            ForEach(albums) { album in
                                NavigationLink(value: album) {
                                    CollectionTile(collection: album, aspect: CollectionTile.wideAspect)
                                        .overlay(alignment: .topLeading) { SharedChip() }
                                }
                                .buttonStyle(.plain)
                                .slinkyCell()
                            }
                        }
                        .padding(Self.spacing)
                    }
                    .slinkyScroll(slinky)
                    .sideScrollable("page-3")
                    .contentMargins(.top, safeArea.top, for: .scrollContent)
                    .contentMargins(.bottom, safeArea.bottom, for: .scrollContent)
                }
            } else {
                ProgressView().tint(.white)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .ignoresSafeArea()
        .background(Color.page)
    }
}

/// Marks a tile as a shared album: a small dark pill with a people icon in its top-left corner.
private struct SharedChip: View {
    var body: some View {
        Image(systemName: "person.2.fill")
            .font(.system(size: 9, weight: .semibold))
            .foregroundStyle(.white)
            .padding(.horizontal, 6)
            .padding(.vertical, 4)
        .background(.black.opacity(0.45), in: .capsule)
        .padding(6)
        .allowsHitTesting(false)
    }
}

#if DEBUG
#Preview("Shared Albums page") {
    NavigationStack {
        SharedAlbumsView(safeArea: .previewPhone)
    }
    .environment(PhotoLibrary.preview())
    .preferredColorScheme(.dark)
}
#endif
