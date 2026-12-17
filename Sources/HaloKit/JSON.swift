import Foundation

/// The one JSON form of Halo's values: the store, the fixtures, the hub socket and the command line share it.
/// Dates are ISO 8601 with milliseconds, such as 2026-12-15T14:32:00.000Z.
public enum HaloJSON {
    public static func encoder() -> JSONEncoder {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .custom(encodeDate)
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        return encoder
    }

    public static func decoder() -> JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .custom(decodeDate)
        return decoder
    }

    private static let withMilliseconds = Date.ISO8601FormatStyle(includingFractionalSeconds: true)
    private static let withSeconds = Date.ISO8601FormatStyle()

    @Sendable private static func encodeDate(_ date: Date, _ encoder: any Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(text(of: date))
    }

    private static let earliest = Date.distantPast.timeIntervalSince1970 * 1000
    private static let latest = Date.distantFuture.timeIntervalSince1970 * 1000

    /// Rounds to the nearest millisecond, then writes whole seconds and the milliseconds apart,
    /// so a binary fraction such as 0.1229999 never turns into .122.
    static func text(of date: Date) -> String {
        let seconds = millis(of: date).quotientAndRemainder(dividingBy: 1000)
        let whole = Date(timeIntervalSince1970: TimeInterval(seconds.quotient)).formatted(withSeconds)
        let fraction = String(format: ".%03lld", seconds.remainder)
        return whole.replacingOccurrences(of: "Z", with: fraction + "Z")
    }

    /// A date from input data can be out of any range. Outside distantPast...distantFuture it takes
    /// the nearer end. NaN takes distantPast.
    static func millis(of date: Date) -> Int64 {
        let millis = (date.timeIntervalSince1970 * 1000).rounded()
        guard millis > earliest else { return Int64(earliest) }
        return Int64(min(millis, latest))
    }

    @Sendable private static func decodeDate(_ decoder: any Decoder) throws -> Date {
        let container = try decoder.singleValueContainer()
        let text = try container.decode(String.self)
        if let date = try? withMilliseconds.parse(text) { return date }
        if let date = try? withSeconds.parse(text) { return date }
        throw DecodingError.dataCorruptedError(in: container, debugDescription: "Not an ISO 8601 date: \(text)")
    }
}
