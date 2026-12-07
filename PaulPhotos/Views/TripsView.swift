import SwiftUI

/// Trips worked out from where and when photos were taken, newest first. Laid out like Collections,
/// two to a row, but with wider tiles.
struct TripsView: View {
    @Environment(PhotoLibrary.self) private var library
    let safeArea: EdgeInsets
    @State private var slinky = SlinkyScroll()

    private static let spacing: CGFloat = 14

    private let columns = [
        GridItem(.flexible(), spacing: spacing, alignment: .top),
        GridItem(.flexible(), spacing: spacing, alignment: .top),
    ]

    var body: some View {
        Group {
            if library.trips.isEmpty {
                if library.isFindingTrips {
                    ProgressView().tint(.white)
                } else {
                    ContentUnavailableView(
                        "No Trips Yet",
                        systemImage: "airplane",
                        description: Text("Photos with a location taken well away from home show up here as trips.")
                    )
                }
            } else {
                ScrollView {
                    LazyVGrid(columns: columns, spacing: Self.spacing) {
                        ForEach(library.trips) { trip in
                            NavigationLink(value: trip) {
                                CollectionTile(collection: trip, aspect: CollectionTile.wideAspect)
                            }
                            .buttonStyle(.plain)
                            .slinkyCell()
                        }
                    }
                    .padding(Self.spacing)
                }
                .slinkyScroll(slinky)
                .contentMargins(.top, safeArea.top, for: .scrollContent)
                .contentMargins(.bottom, safeArea.bottom, for: .scrollContent)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .ignoresSafeArea()
        .background(Color.page)
    }
}

#if DEBUG
#Preview("Trips page") {
    NavigationStack {
        TripsView(safeArea: .previewPhone)
    }
    .environment(PhotoLibrary.preview())
    .preferredColorScheme(.dark)
}
#endif
