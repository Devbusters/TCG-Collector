import Foundation

public enum CatalogueError: LocalizedError, Equatable {
    case unreadableDownload
    case unexpectedFormat
    case server(status: Int)

    public var errorDescription: String? {
        switch self {
        case .unreadableDownload:
            "The downloaded card file is damaged or incomplete. Try again."
        case .unexpectedFormat:
            "The card file isn't in the format this version of the app expects."
        case .server(let status):
            "Scryfall couldn't send the card file (error \(status)). Try again later."
        }
    }
}
