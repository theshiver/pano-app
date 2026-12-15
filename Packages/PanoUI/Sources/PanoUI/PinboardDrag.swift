import SwiftUI
import UniformTypeIdentifiers

/// What a dragged pinboard button carries to reorder boards in the rail.
struct PinboardDrag: Codable, Transferable, Sendable {
    var id: Int64

    static var transferRepresentation: some TransferRepresentation {
        CodableRepresentation(contentType: .panoPinboard)
    }
}

extension UTType {
    static let panoPinboard = UTType(exportedAs: "com.cancetin.pano.pinboard")
}
