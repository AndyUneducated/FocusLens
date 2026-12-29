import Foundation

/// How much memory FocusLens allows itself, scaled to the machine it runs on.
///
/// Looking ahead makes browsing instant, but it must never be the reason a Mac starts swapping.
/// A machine with little memory gets small caches and a short look-ahead; a machine with plenty
/// gets more. On top of these fixed sizes, `allowsPrefetch` is asked before every speculative
/// decode, so look-ahead stops as soon as the system is short of memory, whatever its size.
public struct MemoryPolicy: Equatable, Sendable {
    /// Budget for screen-size and full-resolution pictures, in megabytes.
    public var displayCacheMB: Int
    /// Budget for the small look-ahead previews, in megabytes.
    public var previewCacheMB: Int
    /// How many photos ahead (in the direction of travel) get a preview. Fewer are kept behind.
    public var previewWindow: Int
    /// Speculative work stops when the system has less than this available, in megabytes.
    public var reserveMB: Int
    /// Speculative work stops when this process holds more than this, in megabytes.
    public var footprintLimitMB: Int

    public init(displayCacheMB: Int, previewCacheMB: Int, previewWindow: Int, reserveMB: Int, footprintLimitMB: Int) {
        self.displayCacheMB = displayCacheMB
        self.previewCacheMB = previewCacheMB
        self.previewWindow = previewWindow
        self.reserveMB = reserveMB
        self.footprintLimitMB = footprintLimitMB
    }

    public init(physicalBytes: UInt64) {
        let gb = Double(physicalBytes) / 1_073_741_824
        switch gb {
        case ..<12:      // 8 GB machines
            self.init(displayCacheMB: 320, previewCacheMB: 48, previewWindow: 3, reserveMB: 1024, footprintLimitMB: 1000)
        case ..<24:      // 16–18 GB
            self.init(displayCacheMB: 512, previewCacheMB: 96, previewWindow: 5, reserveMB: 1536, footprintLimitMB: 1800)
        case ..<48:      // 24–36 GB
            self.init(displayCacheMB: 768, previewCacheMB: 160, previewWindow: 8, reserveMB: 2560, footprintLimitMB: 2600)
        default:         // 48 GB and more
            self.init(displayCacheMB: 1024, previewCacheMB: 224, previewWindow: 10, reserveMB: 4096, footprintLimitMB: 3200)
        }
    }

    /// Photos kept behind the current one, for a quick step back.
    public var previewWindowBehind: Int { max(2, previewWindow / 3) }

    /// Whether a speculative decode may start right now.
    public func allowsPrefetch(availableBytes: UInt64, footprintBytes: UInt64) -> Bool {
        availableBytes >= UInt64(reserveMB) * 1_048_576 && footprintBytes <= UInt64(footprintLimitMB) * 1_048_576
    }

    /// Indices to look ahead to, nearest first and favouring the direction of travel.
    /// For example index 10, moving forward, window 5, behind 2: 11, 12, 9, 13, 14, 8, 15.
    public func previewOrder(around index: Int, direction: Int, count: Int) -> [Int] {
        let forward = direction >= 0 ? 1 : -1
        var order: [Int] = []
        var ahead = 1, behind = 1
        while ahead <= previewWindow || behind <= previewWindowBehind {
            for _ in 0..<2 where ahead <= previewWindow {
                order.append(index + forward * ahead)
                ahead += 1
            }
            if behind <= previewWindowBehind {
                order.append(index - forward * behind)
                behind += 1
            }
        }
        return order.filter { $0 >= 0 && $0 < count }
    }

    /// Whether `candidate` is still worth a preview when the user is at `index`.
    public func isInPreviewWindow(_ candidate: Int, around index: Int, direction: Int) -> Bool {
        let forward = direction >= 0 ? 1 : -1
        let distance = (candidate - index) * forward
        return distance > 0 ? distance <= previewWindow : -distance <= previewWindowBehind
    }
}
