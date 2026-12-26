import SwiftUI

/// The iPhone Duo's fold as a layout input, in the coordinate space of the view that asked.
struct FoldInfo: Equatable {
    var frame: CGRect
    var isActive: Bool
    var isVertical: Bool { frame.height > frame.width }

    /// Used when the system reports no fold (iPhone, iPad, or an SDK older than Xcode 27.1):
    /// a centred, inactive 40 pt crease, the size the Duo simulator reports. Layouts that always
    /// leave this gap behave identically on a flat Duo and never jump when it is folded.
    static func assumed(in size: CGSize) -> FoldInfo {
        FoldInfo(frame: CGRect(x: size.width / 2 - 20, y: 0, width: 40, height: size.height), isActive: false)
    }
}

private struct FoldOverrideKey: EnvironmentKey { static let defaultValue: FoldInfo? = nil }
extension EnvironmentValues {
    /// Debug harness hook: pretends the device is in a given pose.
    var foldOverride: FoldInfo? {
        get { self[FoldOverrideKey.self] }
        set { self[FoldOverrideKey.self] = newValue }
    }
}

extension GeometryProxy {
    func fold(override: FoldInfo?) -> FoldInfo {
        if let override { return override }
        #if DUO_SDK
        // Requires the iOS 27.1 SDK (Xcode 27.1). Enable by adding DUO_SDK to
        // SWIFT_ACTIVE_COMPILATION_CONDITIONS; see README.
        if let region = reservedRegions(kind: .division, options: .includeInactive).first {
            return FoldInfo(frame: region.frame, isActive: region.isActive)
        }
        #endif
        return .assumed(in: size)
    }
}
