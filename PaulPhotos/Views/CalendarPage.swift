import Photos
import SwiftUI

/// The third page: a year-view calendar, like the Calendar app's, from the year of the first photo
/// to this one, two months across. Days with photos are bright; tap any day to jump the photo grid
/// to the photos nearest it.
struct CalendarPage: View {
    @Environment(PhotoLibrary.self) private var library
    let safeArea: EdgeInsets
    /// A day picked from the pill's date picker: scrolled to and ringed.
    var picked: Date? = nil
    let onSelect: (Date) -> Void

    /// Every day that has a photo or video, as `year * 10000 + month * 100 + day`.
    @State private var photoDays: Set<Int> = []
    @State private var firstYear: Int?
    /// The year the picker last scrolled to, so moving within it can glide instead of jump.
    @State private var scrolledYear: Int?

    private let calendar = Calendar.current
    private var thisYear: Int { calendar.component(.year, from: .now) }

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 34) {
                    ForEach(Array((firstYear ?? thisYear)...thisYear), id: \.self) { year in
                        YearSection(year: year, photoDays: photoDays, picked: pickedKey, onSelect: onSelect)
                            .id(year)
                    }
                }
                .padding(.horizontal, 16)
                .padding(.top, 14)
                .padding(.bottom, 24)
            }
            .scrollIndicators(.hidden)
            .sideScrollable("page-2")
            .contentMargins(.top, safeArea.top, for: .scrollContent)
            .contentMargins(.bottom, safeArea.bottom, for: .scrollContent)
            .task(id: firstYear) {
                // Open on this month, not on the first year: to the year first, so its months
                // are built, then to the month itself.
                guard firstYear != nil else { return }
                try? await Task.sleep(for: .milliseconds(50))
                proxy.scrollTo(thisYear, anchor: .top)
                try? await Task.sleep(for: .milliseconds(50))
                proxy.scrollTo(MonthID(year: thisYear, month: calendar.component(.month, from: .now)), anchor: .center)
            }
            .task(id: pickedMonth) {
                guard let pickedMonth else { return }
                // Another year may not be built yet: jump to it first, then glide to the month.
                if pickedMonth.year != scrolledYear {
                    proxy.scrollTo(pickedMonth.year, anchor: .top)
                    scrolledYear = pickedMonth.year
                    try? await Task.sleep(for: .milliseconds(30))
                }
                withAnimation(.smooth(duration: 0.35)) { proxy.scrollTo(pickedMonth, anchor: .center) }
            }
        }
        .ignoresSafeArea()
        .background(Color.page)
        .task(id: library.allAssets?.count) { await findPhotoDays() }
    }

    private var pickedMonth: MonthID? {
        guard let picked else { return nil }
        let parts = calendar.dateComponents([.year, .month], from: picked)
        return MonthID(year: parts.year ?? thisYear, month: parts.month ?? 1)
    }

    /// The picked day, as `year * 10000 + month * 100 + day`.
    private var pickedKey: Int? {
        guard let picked else { return nil }
        let p = calendar.dateComponents([.year, .month, .day], from: picked)
        return (p.year ?? 0) * 10000 + (p.month ?? 0) * 100 + (p.day ?? 0)
    }

    /// Reads every photo's date once, off the main thread.
    private func findPhotoDays() async {
        guard let all = library.allAssets, let fetch = all.fetchResult else { return }
        let (days, first) = await Task.detached(priority: .utility) { () -> (Set<Int>, Int?) in
            let calendar = Calendar.current
            var days = Set<Int>()
            var first: Int?
            fetch.enumerateObjects { asset, _, _ in
                guard let date = asset.creationDate else { return }
                let parts = calendar.dateComponents([.year, .month, .day], from: date)
                guard let y = parts.year, let m = parts.month, let d = parts.day else { return }
                days.insert(y * 10000 + m * 100 + d)
                first = min(first ?? y, y)
            }
            return (days, first)
        }.value
        photoDays = days
        firstYear = first
    }
}

private struct MonthID: Hashable {
    let year: Int
    let month: Int
}

/// Calendar's red, for today and the current month and year.
private let calendarRed = Color(red: 1, green: 0.27, blue: 0.23)

private struct YearSection: View {
    let year: Int
    let photoDays: Set<Int>
    let picked: Int?
    let onSelect: (Date) -> Void

    private var isThisYear: Bool { Calendar.current.component(.year, from: .now) == year }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(String(year))
                .font(.avenir(size: 34, weight: .bold))
                .foregroundStyle(isThisYear ? calendarRed : .white)
                .padding(.leading, 2)
            Rectangle()
                .fill(.white.opacity(0.14))
                .frame(height: 0.5)
            // Not lazy: a year's months are all built with it, so the picker can scroll to any of them.
            Grid(horizontalSpacing: 22, verticalSpacing: 26) {
                ForEach(0..<6, id: \.self) { row in
                    GridRow(alignment: .top) {
                        ForEach([row * 2 + 1, row * 2 + 2], id: \.self) { month in
                            MonthGrid(year: year, month: month, photoDays: photoDays, picked: picked, onSelect: onSelect)
                                .id(MonthID(year: year, month: month))
                        }
                    }
                }
            }
        }
    }
}

/// One small month: its name, then its days in weeks, today circled in red.
private struct MonthGrid: View {
    let year: Int
    let month: Int
    let photoDays: Set<Int>
    let picked: Int?
    let onSelect: (Date) -> Void

    private let calendar = Calendar.current

    var body: some View {
        let today = calendar.dateComponents([.year, .month, .day], from: .now)
        let isThisMonth = today.year == year && today.month == month
        let first = calendar.date(from: DateComponents(year: year, month: month, day: 1)) ?? .now
        let dayCount = calendar.range(of: .day, in: .month, for: first)?.count ?? 30
        // Blank cells before the 1st, so it lands under its weekday.
        let lead = (calendar.component(.weekday, from: first) - calendar.firstWeekday + 7) % 7

        VStack(alignment: .leading, spacing: 6) {
            Text(calendar.monthSymbols[month - 1])
                .font(.avenir(size: 17, weight: .semibold))
                .foregroundStyle(isThisMonth ? calendarRed : .white)
                .padding(.leading, 4)

            Grid(horizontalSpacing: 0, verticalSpacing: 1) {
                ForEach(0..<6, id: \.self) { week in
                    GridRow {
                        ForEach(0..<7, id: \.self) { weekday in
                            let day = week * 7 + weekday - lead + 1
                            if (1...dayCount).contains(day) {
                                DayCell(
                                    day: day,
                                    isToday: isThisMonth && today.day == day,
                                    hasPhotos: photoDays.contains(year * 10000 + month * 100 + day),
                                    isPicked: picked == year * 10000 + month * 100 + day
                                ) {
                                    if let date = calendar.date(from: DateComponents(year: year, month: month, day: day, hour: 12)) {
                                        onSelect(date)
                                    }
                                }
                            } else {
                                Color.clear.frame(height: 24)
                            }
                        }
                    }
                }
            }
        }
    }
}

private struct DayCell: View {
    let day: Int
    let isToday: Bool
    let hasPhotos: Bool
    var isPicked = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(String(day))
                .font(.avenir(size: 12, weight: hasPhotos || isToday ? .semibold : .regular))
                .foregroundStyle(isToday ? .white : hasPhotos ? .white : .white.opacity(0.3))
                .frame(width: 22, height: 22)
                .background {
                    if isToday { Circle().fill(calendarRed) }
                }
                .overlay {
                    if isPicked { Circle().strokeBorder(.white, lineWidth: 1.5).padding(-1) }
                }
                .frame(maxWidth: .infinity)
                .frame(height: 24)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(day)\(hasPhotos ? ", has photos" : "")")
    }
}
