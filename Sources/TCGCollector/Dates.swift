import Foundation

extension Date {
    /// The day in the Mac's long style, so every date in the app looks alike.
    var dayText: String { formatted(date: .long, time: .omitted) }
}
