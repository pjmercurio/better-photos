import Foundation
import Photos

/// Turns what was typed in the search bar into photos. Understands dates ("March 2024", "july 4",
/// "summer 2023", "last month", "2019", "7/4/2023") and subjects: what Vision saw in the photos
/// ("beach", "dogs", "sunset") and album names. Both together narrow it down: "beach 2023".
nonisolated enum PhotoSearch {
    struct Input: @unchecked Sendable {
        let text: String
        let all: AssetList
        let albums: [PhotoCollection]
        let subjects: [String: [String]]
        /// Inside a collection: only its photos are searched.
        var scope: AssetList? = nil
    }

    struct Result: Sendable {
        let assets: AssetList
        /// "Summer 2023", "beach", "beach · March 2024"
        let summary: String
    }

    /// `nil` when there's nothing to search for yet.
    static func run(_ input: Input) -> Result? {
        let earliestYear = input.all.first?.creationDate.map { Calendar.current.component(.year, from: $0) }
            ?? Calendar.current.component(.year, from: .now)
        var parsed = QueryParser.parse(input.text, earliestYear: earliestYear)

        var predicates = [NSPredicate(
            format: "mediaType == %d OR mediaType == %d",
            PHAssetMediaType.image.rawValue, PHAssetMediaType.video.rawValue
        )]
        var described: [String] = []

        // A few words mean a kind of item rather than a subject.
        parsed.words.removeAll { word in
            switch word {
            case "video", "videos", "movie", "movies":
                predicates.append(NSPredicate(format: "mediaType == %d", PHAssetMediaType.video.rawValue))
                described.append("videos")
                return true
            case "favorite", "favorites", "favourite", "favourites", "loved", "hearted":
                predicates.append(NSPredicate(format: "isFavorite == YES"))
                described.append("favorites")
                return true
            default:
                return false
            }
        }

        var ids: Set<String>?
        for word in parsed.words {
            let matches = subjectMatches(for: word, subjects: input.subjects, albums: input.albums)
            ids = ids.map { $0.intersection(matches) } ?? matches
        }
        described.append(contentsOf: parsed.words)

        if let scope = input.scope {
            var inScope = Set<String>()
            inScope.reserveCapacity(scope.count)
            for asset in scope { inScope.insert(asset.localIdentifier) }
            ids = ids.map { $0.intersection(inScope) } ?? inScope
        }

        if let date = parsed.date {
            predicates.append(NSCompoundPredicate(orPredicateWithSubpredicates: date.ranges.map { range in
                NSPredicate(format: "creationDate >= %@ AND creationDate < %@", range.lowerBound as NSDate, range.upperBound as NSDate)
            }))
            described.append(date.label)
        }

        guard !described.isEmpty else { return nil }

        let options = PHFetchOptions()
        options.sortDescriptors = [NSSortDescriptor(key: "creationDate", ascending: true)]
        options.predicate = NSCompoundPredicate(andPredicateWithSubpredicates: predicates)

        let assets: AssetList
        if let ids {
            assets = ids.isEmpty
                ? .empty
                : AssetList(fetchResult: PHAsset.fetchAssets(withLocalIdentifiers: Array(ids), options: options))
        } else {
            assets = AssetList(fetchResult: PHAsset.fetchAssets(with: options))
        }
        return Result(assets: assets, summary: described.joined(separator: " · "))
    }

    /// Photos Vision labelled with this word, plus everything in albums whose name has it.
    private static func subjectMatches(for word: String, subjects: [String: [String]], albums: [PhotoCollection]) -> Set<String> {
        let forms = Set([word, singular(word)])
        var result = Set<String>()

        for (label, ids) in subjects {
            // Vision's labels look like "sunset_sunrise" or "water_body".
            let parts = label.split(separator: "_").map(String.init)
            let hit = parts.contains { part in
                forms.contains(part) || forms.contains(singular(part))
                    || (word.count >= 4 && part.hasPrefix(word))
            }
            if hit { result.formUnion(ids) }
        }

        for album in albums where album.kind == .album {
            let titleWords = album.title.lowercased().split { !$0.isLetter && !$0.isNumber }.map(String.init)
            if titleWords.contains(where: { forms.contains($0) || forms.contains(singular($0)) }) {
                for asset in album.assets { result.insert(asset.localIdentifier) }
            }
        }
        return result
    }

    /// Good enough for search: dogs → dog, beaches → beach, puppies → puppy.
    private static func singular(_ word: String) -> String {
        guard word.count > 3 else { return word }
        if word.hasSuffix("ies") { return String(word.dropLast(3)) + "y" }
        if word.hasSuffix("ches") || word.hasSuffix("shes") || word.hasSuffix("xes") { return String(word.dropLast(2)) }
        if word.hasSuffix("s"), !word.hasSuffix("ss") { return String(word.dropLast()) }
        return word
    }
}

/// When a photo was taken, as one or more ranges of time.
nonisolated struct DateQuery: Sendable {
    var ranges: [Range<Date>]
    var label: String
}

nonisolated enum QueryParser {
    struct Parsed {
        var date: DateQuery?
        /// Whatever wasn't part of the date, for matching subjects.
        var words: [String]
    }

    private static let months: [String: Int] = {
        var map: [String: Int] = [:]
        let names = ["january", "february", "march", "april", "may", "june", "july", "august",
                     "september", "october", "november", "december"]
        for (index, name) in names.enumerated() {
            map[name] = index + 1
            map[String(name.prefix(3))] = index + 1
        }
        map["sept"] = 9
        return map
    }()

    private static let seasons = ["spring", "summer", "fall", "autumn", "winter"]
    private static let fillers: Set<String> = ["in", "on", "from", "of", "the", "a", "an", "at", "with", "and",
                                               "my", "photos", "photo", "pictures", "picture", "pics", "pic", "during"]

    static func parse(_ text: String, earliestYear: Int, now: Date = .now) -> Parsed {
        let calendar = Calendar.current
        let tokens = text.lowercased()
            .replacingOccurrences(of: ",", with: " ")
            .split(whereSeparator: \.isWhitespace)
            .map(String.init)

        var year: Int?
        var month: Int?
        var day: Int?
        var season: String?
        var relative: DateQuery?
        var words: [String] = []

        var index = 0
        while index < tokens.count {
            let token = tokens[index]
            let next = index + 1 < tokens.count ? tokens[index + 1] : nil

            if let phrase = next.map({ "\(token) \($0)" }), let found = relativeRange(phrase, now: now) {
                relative = found
                index += 2
                continue
            }
            if let found = relativeRange(token, now: now) {
                relative = found
            } else if let numeric = numericDate(token) {
                year = numeric.year ?? year
                month = numeric.month ?? month
                day = numeric.day ?? day
            } else if let value = months[token] {
                month = value
            } else if seasons.contains(token) {
                season = token == "autumn" ? "fall" : token
            } else if let value = Int(token), token.count == 4, (1900...2100).contains(value) {
                year = value
            } else if let value = dayNumber(token), month != nil || monthFollows(tokens, after: index) {
                day = value
            } else if !fillers.contains(token) {
                words.append(token)
            }
            index += 1
        }

        if let relative { return Parsed(date: relative, words: words) }

        let thisYear = calendar.component(.year, from: now)
        let years = year.map { [$0] } ?? Array(min(earliestYear, thisYear)...thisYear)

        func start(_ y: Int, _ m: Int, _ d: Int = 1) -> Date? {
            calendar.date(from: DateComponents(year: y, month: m, day: d))
        }

        var ranges: [Range<Date>] = []
        var label: String?

        if let season {
            // Meteorological seasons; winter 2023 runs from December 2023 into February 2024.
            let startMonth = ["spring": 3, "summer": 6, "fall": 9, "winter": 12][season]!
            for y in years {
                if let from = start(y, startMonth), let to = calendar.date(byAdding: .month, value: 3, to: from) {
                    ranges.append(from..<to)
                }
            }
            label = season.capitalized + (year.map { " \($0)" } ?? "")
        } else if let month {
            let monthName = calendar.monthSymbols[month - 1]
            for y in years {
                if let day {
                    if let from = start(y, month, day), let to = calendar.date(byAdding: .day, value: 1, to: from),
                       calendar.component(.month, from: from) == month {
                        ranges.append(from..<to)
                    }
                } else if let from = start(y, month), let to = calendar.date(byAdding: .month, value: 1, to: from) {
                    ranges.append(from..<to)
                }
            }
            let dayPart = day.map { " \($0)" } ?? ""
            label = year.map { "\(monthName)\(dayPart), \($0)" } ?? "Every \(monthName)\(dayPart)"
            if day == nil, let year { label = "\(monthName) \(year)" }
        } else if let year, let from = start(year, 1), let to = start(year + 1, 1) {
            ranges.append(from..<to)
            label = String(year)
        }

        guard let label, !ranges.isEmpty else { return Parsed(date: nil, words: words) }
        return Parsed(date: DateQuery(ranges: ranges, label: label), words: words)
    }

    /// "4 july", "4th of july"
    private static func monthFollows(_ tokens: [String], after index: Int) -> Bool {
        var next = index + 1
        if next < tokens.count, tokens[next] == "of" { next += 1 }
        return next < tokens.count && months[tokens[next]] != nil
    }

    /// today, yesterday, this/last week, this/last month, this/last year.
    private static func relativeRange(_ phrase: String, now: Date) -> DateQuery? {
        let calendar = Calendar.current
        func interval(_ unit: Calendar.Component, back: Int) -> Range<Date>? {
            guard let shifted = calendar.date(byAdding: unit, value: -back, to: now),
                  let span = calendar.dateInterval(of: unit, for: shifted) else { return nil }
            return span.start..<span.end
        }
        let table: [String: (Calendar.Component, Int, String)] = [
            "today": (.day, 0, "Today"),
            "yesterday": (.day, 1, "Yesterday"),
            "this week": (.weekOfYear, 0, "This week"),
            "last week": (.weekOfYear, 1, "Last week"),
            "this month": (.month, 0, "This month"),
            "last month": (.month, 1, "Last month"),
            "this year": (.year, 0, "This year"),
            "last year": (.year, 1, "Last year"),
        ]
        guard let (unit, back, label) = table[phrase], let range = interval(unit, back: back) else { return nil }
        return DateQuery(ranges: [range], label: label)
    }

    /// 7/4/2023, 7/4/23, 7/4, 7/2023, 2023-07-04.
    private static func numericDate(_ token: String) -> (year: Int?, month: Int?, day: Int?)? {
        if token.contains("-") {
            let parts = token.split(separator: "-").compactMap { Int($0) }
            guard parts.count == 3, parts[0] > 1900, (1...12).contains(parts[1]), (1...31).contains(parts[2]) else { return nil }
            return (parts[0], parts[1], parts[2])
        }
        guard token.contains("/") else { return nil }
        let parts = token.split(separator: "/").map(String.init)
        let numbers = parts.compactMap { Int($0) }
        guard numbers.count == parts.count, (2...3).contains(numbers.count), (1...12).contains(numbers[0]) else { return nil }
        func fullYear(_ value: Int) -> Int { value < 100 ? 2000 + value : value }
        if numbers.count == 3 {
            guard (1...31).contains(numbers[1]) else { return nil }
            return (fullYear(numbers[2]), numbers[0], numbers[1])
        }
        // m/yyyy or m/d
        if numbers[1] > 31 { return (fullYear(numbers[1]), numbers[0], nil) }
        return (nil, numbers[0], numbers[1])
    }

    /// 4, 4th, 21st…
    private static func dayNumber(_ token: String) -> Int? {
        let digits = token.prefix { $0.isNumber }
        let rest = token.dropFirst(digits.count)
        guard !digits.isEmpty, ["", "st", "nd", "rd", "th"].contains(rest), let value = Int(digits), (1...31).contains(value) else { return nil }
        return value
    }
}
