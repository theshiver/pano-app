import SwiftUI

/// Unified drop payload accepted by a pinboard rail button: either a clip to add or a board to reorder.
enum PinboardDropItem: Transferable, Sendable {
    case clip(ClipDrag)
    case pinboard(PinboardDrag)

    static var transferRepresentation: some TransferRepresentation {
        ProxyRepresentation(importing: { (drag: ClipDrag) in .clip(drag) })
        ProxyRepresentation(importing: { (drag: PinboardDrag) in .pinboard(drag) })
    }
}
