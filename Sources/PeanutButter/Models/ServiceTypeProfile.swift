import Foundation

/// A clock time (hour & minute in 24-hour storage) used for Service Type start times and setlist schedules.
public struct ServiceStartTime: Codable, Hashable, Comparable, Sendable {
    public var hour: Int
    public var minute: Int

    public init(hour: Int, minute: Int) {
        self.hour = max(0, min(23, hour))
        self.minute = max(0, min(59, minute))
    }

    public init(date: Date, calendar: Calendar = .current) {
        let comps = calendar.dateComponents([.hour, .minute], from: date)
        self.init(hour: comps.hour ?? 9, minute: comps.minute ?? 0)
    }

    public static func < (lhs: ServiceStartTime, rhs: ServiceStartTime) -> Bool {
        if lhs.hour != rhs.hour { return lhs.hour < rhs.hour }
        return lhs.minute < rhs.minute
    }

    public var formatted: String {
        let h12 = (hour % 12 == 0) ? 12 : (hour % 12)
        let ampm = hour >= 12 ? "PM" : "AM"
        return String(format: "%d:%02d %@", h12, minute, ampm)
    }

    public func toDate(on baseDate: Date, calendar: Calendar = .current) -> Date {
        var comps = calendar.dateComponents([.year, .month, .day], from: baseDate)
        comps.hour = hour
        comps.minute = minute
        comps.second = 0
        return calendar.date(from: comps) ?? baseDate
    }

    public static func parse(_ raw: String?) -> [ServiceStartTime] {
        guard let raw = raw?.trimmingCharacters(in: .whitespacesAndNewlines),
              !raw.isEmpty,
              raw.lowercased() != "none" else {
            return []
        }

        let formatter12 = DateFormatter()
        formatter12.locale = Locale(identifier: "en_US_POSIX")
        formatter12.dateFormat = "h:mm a"

        let formatter12Compact = DateFormatter()
        formatter12Compact.locale = Locale(identifier: "en_US_POSIX")
        formatter12Compact.dateFormat = "h:mma"

        let formatter24 = DateFormatter()
        formatter24.locale = Locale(identifier: "en_US_POSIX")
        formatter24.dateFormat = "H:mm"

        let calendar = Calendar.current
        let separators = CharacterSet(charactersIn: ",•")
        var parsed: Set<ServiceStartTime> = []

        for chunk in raw.components(separatedBy: separators) {
            let trimmed = chunk.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { continue }
            if let dt = formatter12.date(from: trimmed)
                ?? formatter12Compact.date(from: trimmed)
                ?? formatter24.date(from: trimmed) {
                parsed.insert(ServiceStartTime(date: dt, calendar: calendar))
            }
        }
        return parsed.sorted()
    }

    public static func parse(_ strings: [String]?) -> [ServiceStartTime] {
        guard let strings, !strings.isEmpty else { return [] }
        var parsed: Set<ServiceStartTime> = []
        for s in strings {
            for t in parse(s) {
                parsed.insert(t)
            }
        }
        return parsed.sorted()
    }

    public static func formatList(_ times: [ServiceStartTime]) -> String {
        Array(Set(times)).sorted().map(\.formatted).joined(separator: ", ")
    }
}

/// Reusable Service Type profile carrying scheduling and organization defaults for new setlists.
public struct ServiceTypeProfile: Identifiable, Codable, Hashable, Sendable {
    public var id: UUID
    public var name: String
    /// Calendar weekday (`1 = Sunday` ... `7 = Saturday`), or `nil` for any day.
    public var defaultWeekday: Int?
    public var startTimes: [ServiceStartTime]
    public var nameTemplate: String?
    public var defaultSaveToCloud: Bool
    public var updatedAt: Date

    public static let weekdayOptions: [(value: Int?, label: String)] = [
        (nil, "None"),
        (1, "Sunday"),
        (2, "Monday"),
        (3, "Tuesday"),
        (4, "Wednesday"),
        (5, "Thursday"),
        (6, "Friday"),
        (7, "Saturday")
    ]

    public static let templateTokens: [String] = ["{Name}", "{M.d.yy}", "{M/d/yy}", "{MMM d}"]

    public init(
        id: UUID = UUID(),
        name: String,
        defaultWeekday: Int? = nil,
        startTimes: [ServiceStartTime] = [],
        nameTemplate: String? = "{Name} - {M.d.yy}",
        defaultSaveToCloud: Bool = true,
        updatedAt: Date = Date()
    ) {
        self.id = id
        self.name = name
        if let wd = defaultWeekday, (1...7).contains(wd) {
            self.defaultWeekday = wd
        } else {
            self.defaultWeekday = nil
        }
        self.startTimes = Array(Set(startTimes)).sorted()
        self.nameTemplate = nameTemplate
        self.defaultSaveToCloud = defaultSaveToCloud
        self.updatedAt = updatedAt
    }

    public var weekdaySummary: String {
        guard let wd = defaultWeekday,
              let label = Self.weekdayOptions.first(where: { $0.value == wd })?.label else {
            return "Any day"
        }
        return "\(label)s"
    }

    public var formattedStartTimes: String {
        ServiceStartTime.formatList(startTimes)
    }

    /// Returns the next occurrence of `defaultWeekday` on or after `referenceDate`, or `referenceDate` if unset.
    public func nextOccurrenceDate(from referenceDate: Date = Date(), calendar: Calendar = .current) -> Date {
        guard let targetWeekday = defaultWeekday, (1...7).contains(targetWeekday) else {
            return referenceDate
        }
        let currentWeekday = calendar.component(.weekday, from: referenceDate)
        let deltaDays = (targetWeekday - currentWeekday + 7) % 7
        return calendar.date(byAdding: .day, value: deltaDays, to: referenceDate) ?? referenceDate
    }

    /// Renders `nameTemplate` using the profile's name and the given date.
    public func renderSetlistName(for date: Date, calendar: Calendar = .current) -> String {
        let trimmedTemplate = nameTemplate?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let trimmedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let effectiveName = trimmedName.isEmpty ? "Service" : trimmedName
        guard !trimmedTemplate.isEmpty else { return effectiveName }

        var cal = calendar
        cal.locale = Locale(identifier: "en_US_POSIX")
        let m = cal.component(.month, from: date)
        let d = cal.component(.day, from: date)
        let y = cal.component(.year, from: date)
        let yy = String(format: "%02d", y % 100)

        let mmmD = DateFormatter()
        mmmD.locale = Locale(identifier: "en_US_POSIX")
        mmmD.calendar = cal
        mmmD.dateFormat = "MMM d"

        let mmmDYear = DateFormatter()
        mmmDYear.locale = Locale(identifier: "en_US_POSIX")
        mmmDYear.calendar = cal
        mmmDYear.dateFormat = "MMM d, yyyy"

        let iso = String(format: "%04d-%02d-%02d", y, m, d)

        return trimmedTemplate
            .replacingOccurrences(of: "{Name}", with: effectiveName)
            .replacingOccurrences(of: "{Service}", with: effectiveName)
            .replacingOccurrences(of: "{M.d.yy}", with: "\(m).\(d).\(yy)")
            .replacingOccurrences(of: "{M/d/yy}", with: "\(m)/\(d)/\(yy)")
            .replacingOccurrences(of: "{MMM d, yyyy}", with: mmmDYear.string(from: date))
            .replacingOccurrences(of: "{MMM d}", with: mmmD.string(from: date))
            .replacingOccurrences(of: "{yyyy-MM-dd}", with: iso)
    }
}
