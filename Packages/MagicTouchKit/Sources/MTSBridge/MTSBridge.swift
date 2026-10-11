import CMultitouch
import TouchCore

/// Bridge to the private MultitouchSupport framework.
///
/// This is the only target that touches private API. It is a placeholder in M0;
/// device loading and frame forwarding arrive in M1 (docs/03).
public enum MTSBridgeModule {
    /// The struct layout version declared by the `CMultitouch` header.
    public static var headerLayoutVersion: Int32 {
        cmt_header_layout_version()
    }
}
