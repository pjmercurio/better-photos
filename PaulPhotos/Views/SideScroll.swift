import SwiftUI

/// Connects the scroll pill (opposite the island, with the phone on its side) to whichever page or
/// album is showing: that scroll view says how far down it is, and the pill asks it to go elsewhere.
@Observable
final class SideScroller {
    static let shared = SideScroller()

    /// The pager's current page.
    var pageID: String?
    /// Albums opened over the pager, newest last; the top one is the one showing.
    private var albumIDs: [String] = []
    var activeID: String? { albumIDs.last ?? pageID }

    /// How far down the showing scroll view is, from 0 at the top to 1 at the bottom; `nil` when it
    /// can't scroll (everything fits, or a map).
    private(set) var fraction: CGFloat?
    /// The latest place the pill asked for. A new value each time, so the same spot twice still moves.
    private(set) var request: Request?

    struct Request: Equatable {
        let id: String
        let fraction: CGFloat
        let serial: Int
    }

    func report(id: String, fraction: CGFloat?) {
        guard id == activeID, fraction != self.fraction else { return }
        self.fraction = fraction
    }

    func scroll(to fraction: CGFloat) {
        guard let activeID else { return }
        request = Request(id: activeID, fraction: fraction, serial: (request?.serial ?? 0) + 1)
        self.fraction = fraction
    }

    func albumAppeared(_ id: String) {
        albumIDs.removeAll { $0 == id }
        albumIDs.append(id)
        fraction = nil
    }

    func albumDisappeared(_ id: String) {
        albumIDs.removeAll { $0 == id }
        fraction = nil
    }

    func pageChanged(_ id: String) {
        guard id != pageID else { return }
        pageID = id
        if albumIDs.isEmpty { fraction = nil }
    }
}

/// Where a scroll view is between its top and bottom, in content offsets.
private struct SideScrollRange: Equatable {
    var offset: CGFloat
    var top: CGFloat
    var bottom: CGFloat
}

extension View {
    /// Lets the scroll pill drive this scroll view while `id` is the page or album showing. Pass
    /// `position` when the scroll view already has a scroll position of its own.
    /// `nil` leaves it alone (search results, which the pill doesn't drive).
    func sideScrollable(_ id: String?, position: Binding<ScrollPosition>? = nil) -> some View {
        modifier(SideScrollable(id: id, external: position))
    }
}

private struct SideScrollable: ViewModifier {
    let id: String?
    let external: Binding<ScrollPosition>?
    @State private var own = ScrollPosition()
    @State private var range = SideScrollRange(offset: 0, top: 0, bottom: 0)

    private var scroller: SideScroller { .shared }

    @ViewBuilder func body(content: Content) -> some View {
        if let id {
            driven(content, id: id)
        } else {
            content
        }
    }

    private func driven(_ content: Content, id: String) -> some View {
        Group {
            if external == nil {
                content.scrollPosition($own)
            } else {
                content
            }
        }
        .onScrollGeometryChange(for: SideScrollRange.self) { geometry in
            SideScrollRange(
                offset: geometry.contentOffset.y,
                top: -geometry.contentInsets.top,
                bottom: geometry.contentSize.height + geometry.contentInsets.bottom - geometry.containerSize.height
            )
        } action: { _, new in
            range = new
            report(id)
        }
        .onChange(of: scroller.activeID) { report(id) }
        .onChange(of: scroller.request) { _, request in
            guard let request, request.id == id, range.bottom > range.top else { return }
            let y = range.top + request.fraction * (range.bottom - range.top)
            if let external { external.wrappedValue.scrollTo(y: y) } else { own.scrollTo(y: y) }
        }
    }

    private func report(_ id: String) {
        let span = range.bottom - range.top
        scroller.report(id: id, fraction: span > 1 ? min(max((range.offset - range.top) / span, 0), 1) : nil)
    }
}

/// The pill opposite the island: the same black capsule, with a thumb showing how far down the page
/// is. Drag along it to scroll; the top of the pill is the top of the page.
struct SideScrollPill: View {
    private var scroller: SideScroller { .shared }
    @State private var isDragging = false

    static let size = CGSize(width: IslandSearch.islandSize.height + 2, height: IslandSearch.islandSize.width + 80)
    /// Room at each end of the track, inside the capsule's rounded ends.
    private static let trackInset: CGFloat = 24
    private static let thumbSize = CGSize(width: 5, height: 22)

    var body: some View {
        let track = Self.size.height - Self.trackInset * 2
        let fraction = scroller.fraction
        ZStack(alignment: .top) {
            Capsule()
                .fill(.white.opacity(0.14))
                .frame(width: 3, height: track)
                .padding(.top, Self.trackInset)
            Capsule()
                .fill(.white)
                .frame(width: isDragging ? 9 : Self.thumbSize.width, height: Self.thumbSize.height)
                .offset(y: Self.trackInset - Self.thumbSize.height / 2 + (fraction ?? 0) * track)
                .opacity(fraction == nil ? 0.25 : 1)
                .animation(.spring(duration: 0.25, bounce: 0.3), value: isDragging)
        }
        // Pinned to the top, so the track's ends are the same distance from both ends of the pill.
        .frame(width: Self.size.width, height: Self.size.height, alignment: .top)
        .background(.black, in: Capsule())
        .contentShape(Capsule())
        .scaleEffect(isDragging ? 1.04 : 1)
        .animation(.spring(duration: 0.25, bounce: 0.4), value: isDragging)
        .gesture(
            DragGesture(minimumDistance: 0)
                .onChanged { value in
                    guard fraction != nil || isDragging else { return }
                    isDragging = true
                    scroller.scroll(to: min(max((value.location.y - Self.trackInset) / track, 0), 1))
                }
                .onEnded { _ in isDragging = false }
        )
        .sensoryFeedback(.impact(weight: .light), trigger: isDragging) { _, new in new }
        .accessibilityLabel("Scroll")
        .accessibilityValue(fraction.map { "\(Int($0 * 100)) percent" } ?? "")
    }
}
