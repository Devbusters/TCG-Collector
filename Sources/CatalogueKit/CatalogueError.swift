import Foundation

public enum CatalogueError: LocalizedError, Equatable {
    case unreadableDownload
    case unexpectedFormat
    case server(status: Int)
    case priceServer(status: Int)
    case newerPriceHistory

    public var errorDescription: String? {
        switch self {
        case .unreadableDownload:
            "The downloaded file is damaged or incomplete. Try again."
        case .unexpectedFormat:
            "The downloaded file isn't in the format this version of the app expects."
        case .server(let status):
            "Scryfall couldn't send the card file (error \(status)). Try again later."
        case .priceServer(let status):
            "MTGJSON couldn't send the past prices (error \(status)). Try again later."
        case .newerPriceHistory:
            "The price history was saved by a newer version of the app. Install the latest version to add to it."
        }
    }
}
