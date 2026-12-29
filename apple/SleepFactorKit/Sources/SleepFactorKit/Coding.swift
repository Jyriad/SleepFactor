import Foundation

/// The JSON format shared by the database, the on-device cache and the tests.
public enum KitCoding {
    public static func decoder() -> JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .custom { decoder in
            let container = try decoder.singleValueContainer()
            let string = try container.decode(String.self)
            guard let date = parseTimestamp(string) else {
                throw DecodingError.dataCorruptedError(in: container, debugDescription: "Not a timestamp: \(string)")
            }
            return date
        }
        return decoder
    }

    public static func encoder() -> JSONEncoder {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .custom { date, encoder in
            var container = encoder.singleValueContainer()
            try container.encode(formatTimestamp(date))
        }
        return encoder
    }

    /// Reads what Postgres and JavaScript write: any number of fractional digits, `Z` or an offset,
    /// and `T` or a space between date and time. No zone means UTC.
    public static func parseTimestamp(_ string: String) -> Date? {
        let text = Array(string.utf8)
        guard text.count >= 16, let day = Day(string), text[10] == 0x54 || text[10] == 0x20 else { return nil }

        func number(_ from: Int, _ count: Int) -> Int? {
            guard from + count <= text.count else { return nil }
            var value = 0
            for byte in text[from..<(from + count)] {
                guard byte >= 0x30, byte <= 0x39 else { return nil }
                value = value * 10 + Int(byte - 0x30)
            }
            return value
        }

        guard let hour = number(11, 2), text[13] == 0x3A, let minute = number(14, 2) else { return nil }
        var index = 16
        var seconds = 0.0
        if index < text.count, text[index] == 0x3A {
            guard let whole = number(index + 1, 2) else { return nil }
            seconds = Double(whole)
            index += 3
            if index < text.count, text[index] == 0x2E {
                index += 1
                var scale = 0.1
                while index < text.count, text[index] >= 0x30, text[index] <= 0x39 {
                    seconds += Double(text[index] - 0x30) * scale
                    scale /= 10
                    index += 1
                }
            }
        }
        var offset = 0
        if index < text.count, text[index] == 0x2B || text[index] == 0x2D {
            guard let hours = number(index + 1, 2) else { return nil }
            let minutesAt = index + 3 < text.count && text[index + 3] == 0x3A ? index + 4 : index + 3
            offset = (hours * 60 + (number(minutesAt, 2) ?? 0)) * 60 * (text[index] == 0x2D ? -1 : 1)
        } else if index < text.count, text[index] != 0x5A {
            return nil
        }
        let whole = day.ordinal * 86_400 + hour * 3600 + minute * 60 - offset
        return Date(timeIntervalSince1970: Double(whole) + seconds)
    }

    /// `2026-01-31T22:15:00.000Z`, the same text that JavaScript's `toISOString()` writes.
    public static func formatTimestamp(_ date: Date) -> String {
        let millis = Int((date.timeIntervalSince1970 * 1000).rounded())
        let seconds = Int((Double(millis) / 1000).rounded(.down))
        let day = Int((Double(seconds) / 86_400).rounded(.down))
        let rest = seconds - day * 86_400
        func pad(_ value: Int, _ width: Int = 2) -> String {
            let text = String(value)
            return String(repeating: "0", count: max(0, width - text.count)) + text
        }
        return "\(Day(ordinal: day))T\(pad(rest / 3600)):\(pad(rest / 60 % 60)):\(pad(rest % 60)).\(pad(millis - seconds * 1000, 3))Z"
    }
}
