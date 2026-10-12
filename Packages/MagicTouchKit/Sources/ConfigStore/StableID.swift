import CryptoKit
import Foundation

/// Name-derived IDs for hand-written configs (docs/06 §1.1).
///
/// A rule, zone or profile without an `id` gets a UUID version 5 of `"<kind>:" + name`, so the
/// ID stays the same across reloads and between the app and `mtctl`.
public enum StableID {
    /// The namespace UUID of Magic Touch's name-based IDs.
    public static let namespace = UUID(
        uuid: (0x4D, 0x54, 0x43, 0x48, 0x5A, 0x6B, 0x4E, 0x2C, 0x9F, 0x21, 0x3B, 0x7A, 0x0D, 0x11, 0xC0, 0xDE))

    /// The UUID v5 of `"<kind>:" + name` in ``namespace``.
    public static func make(kind: String, name: String) -> UUID {
        uuidV5(namespace: namespace, name: "\(kind):\(name)")
    }

    /// The ID of a rule named `name`.
    public static func rule(_ name: String) -> UUID { make(kind: "rule", name: name) }
    /// The ID of a zone named `name`.
    public static func zone(_ name: String) -> UUID { make(kind: "zone", name: name) }
    /// The ID of a profile named `name`.
    public static func profile(_ name: String) -> UUID { make(kind: "profile", name: name) }

    /// RFC 4122 §4.3: SHA-1 of the namespace bytes and the name, with the version and variant set.
    static func uuidV5(namespace: UUID, name: String) -> UUID {
        var bytes = withUnsafeBytes(of: namespace.uuid) { Array($0) }
        bytes.append(contentsOf: Array(name.utf8))
        var hash = Array(Insecure.SHA1.hash(data: bytes).prefix(16))
        hash[6] = (hash[6] & 0x0F) | 0x50
        hash[8] = (hash[8] & 0x3F) | 0x80
        return UUID(
            uuid: (
                hash[0], hash[1], hash[2], hash[3], hash[4], hash[5], hash[6], hash[7],
                hash[8], hash[9], hash[10], hash[11], hash[12], hash[13], hash[14], hash[15]
            ))
    }
}
