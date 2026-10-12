import ConfigModel
import ConfigStore
import Foundation

/// Finds zones by ID, including presets a rule may pick before the file mentions them.
public enum ZoneLookup {
    /// The ID a preset zone has when a rule refers to it by name (docs/06 §8).
    public static func presetID(_ preset: ZonePreset) -> UUID {
        StableID.zone(preset.defaultName)
    }

    /// The zone with `id` in `zones`, or the preset with that ID.
    public static func zone(_ id: UUID?, in zones: [Zone]) -> Zone? {
        guard let id else { return nil }
        if let zone = zones.first(where: { $0.id == id }) { return zone }
        return ZonePreset.allCases.first { presetID($0) == id }.map { Zone.preset($0, id: id) }
    }
}
