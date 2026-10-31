import CoreGraphics
import Foundation

protocol TileRendering: AnyObject, Sendable {
    func render(_ request: TileRequest, isCancelled: @Sendable () -> Bool) -> CGImage?
}
