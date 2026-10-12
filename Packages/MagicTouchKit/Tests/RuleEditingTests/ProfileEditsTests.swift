// swiftlint:disable line_length
import ConfigModel
import ConfigStore
import Foundation
import GestureEngine
import Testing

@testable import RuleEditing

/// A file where rules refer to profiles by name and by name-derived ID.
private let profilesConfig = """
    {
      "schemaVersion": 1,
      "profiles": [
        { "name": "Safari", "scope": { "type": "apps", "include": ["com.apple.Safari"] } },
        { "name": "Games", "enabled": false, "scope": { "type": "disableIn", "apps": ["com.valve.steam"] } }
      ],
      "rules": [
        { "name": "Middle Click", "trigger": { "fingers": 3, "gesture": "tap" }, "action": "none" },
        { "name": "Close Tab", "profile": "safari", "trigger": { "fingers": 3, "gesture": "doubleTap" }, "action": "none" },
        { "name": "Reload", "profileID": "\(StableID.profile("Safari").uuidString)", "trigger": { "fingers": 4, "gesture": "tap" }, "action": "none" },
        { "name": "Broken", "profile": "Safari", "trigger": { "fingers": 9, "gesture": "tap" }, "action": "none" }
      ]
    }

    """

@Suite struct ProfileEditsTests {
    private func profile(_ name: String, in snapshot: EditorSnapshot) throws -> Profile {
        try #require(snapshot.config.profiles.first { $0.name == name })
    }

    @Test func creatingAProfileAppendsIt() throws {
        let before = try snapshot(profilesConfig)
        let result = try ProfileEdits.create(scope: .apps(include: ["com.apple.mail"]), in: before)
        #expect(result.name == "Profile 1")
        let after = try EditorSnapshot(data: result.data)
        let created = try profile("Profile 1", in: after)
        #expect(created.scope == .apps(include: ["com.apple.mail"]))
        #expect(created.id == StableID.profile("Profile 1"), "A hand-written file gets no IDs")
        #expect(
            text(result.data).contains(
                #"{ "name": "Profile 1", "scope": { "type": "apps", "include": ["com.apple.mail"] } }"#))
        for index in 0..<before.document.ruleCount {
            #expect(after.document.ruleText(at: index) == before.document.ruleText(at: index))
        }
        // The verbose default config gets an ID.
        let verbose = try EditorSnapshot(data: StarterPack.data())
        let withID = try EditorSnapshot(
            data: ProfileEdits.create(name: "Mail", scope: .global(exclude: []), in: verbose).data)
        #expect(withID.document.profiles.last?.object?["id"] != nil)
        #expect(throws: ConfigDocument.EditError.self) {
            try ProfileEdits.create(name: "safari", scope: .global(exclude: []), in: before)
        }
    }

    @Test func renamingRewritesTheRulesThatReferToIt() throws {
        let before = try snapshot(profilesConfig)
        let safari = try profile("Safari", in: before)
        let data = try ProfileEdits.update(safari.id, ProfileChange(name: "Browser"), in: before)
        let after = try EditorSnapshot(data: data)
        let browser = try profile("Browser", in: after)
        #expect(browser.id == StableID.profile("Browser"))
        let written = text(data)
        #expect(written.contains(#""name": "Close Tab", "profile": "Browser""#))
        #expect(written.contains(#""profileID": "\#(StableID.profile("Browser").uuidString)""#))
        #expect(written.contains(#""name": "Broken", "profile": "Browser""#), "Invalid rules follow too")
        #expect(after.rule(named: "Close Tab")?.profileID == browser.id)
        #expect(after.rule(named: "Reload")?.profileID == browser.id)
        #expect(after.document.ruleText(at: 0) == before.document.ruleText(at: 0))
        #expect(after.loaded.warnings.count == before.loaded.warnings.count, "No rule fell back to Default")
    }

    @Test func defaultCantBeRenamedOrDeleted() throws {
        let before = try snapshot(profilesConfig)
        let defaultProfile = try profile("Default", in: before)
        #expect(throws: ConfigDocument.EditError.self) {
            try ProfileEdits.update(defaultProfile.id, ProfileChange(name: "Main"), in: before)
        }
        #expect(throws: ConfigDocument.EditError.self) {
            try ProfileEdits.delete(defaultProfile.id, reassign: .deleteRules, in: before)
        }
    }

    @Test func theImplicitDefaultIsDeclaredWhenChanged() throws {
        let before = try snapshot(profilesConfig)
        let defaultProfile = try profile("Default", in: before)
        let data = try ProfileEdits.update(
            defaultProfile.id, ProfileChange(enabled: false, scope: .global(exclude: ["com.apple.Terminal"])),
            in: before)
        let after = try EditorSnapshot(data: data)
        let changed = try profile("Default", in: after)
        #expect(!changed.enabled)
        #expect(changed.scope == .global(exclude: ["com.apple.Terminal"]))
        #expect(changed.id == defaultProfile.id)
        #expect(
            text(data).contains(
                #"{ "name": "Default", "enabled": false, "scope": { "type": "global", "exclude": ["com.apple.Terminal"] } }"#
            ))
        // Turning a profile back on keeps the key it has.
        let games = try profile("Games", in: before)
        let on = try ProfileEdits.update(games.id, ProfileChange(enabled: true), in: before)
        #expect(text(on).contains(#"{ "name": "Games", "enabled": true, "scope""#))
        // An unchanged edit writes nothing.
        #expect(try ProfileEdits.update(games.id, ProfileChange(enabled: false), in: before) == before.data)
    }

    @Test func deletingAProfileMovesOrDeletesItsRules() throws {
        let before = try snapshot(profilesConfig)
        let safari = try profile("Safari", in: before)
        #expect(throws: ConfigDocument.EditError.self) {
            try ProfileEdits.delete(safari.id, reassign: .refuse, in: before)
        }
        // To Default: the references go away (or point at Default's ID).
        let toDefault = try EditorSnapshot(
            data: ProfileEdits.delete(safari.id, reassign: .profile(StableID.profile("Default")), in: before))
        #expect(!toDefault.config.profiles.contains { $0.name == "Safari" })
        #expect(toDefault.rule(named: "Close Tab")?.profileID == StableID.profile("Default"))
        #expect(toDefault.rule(named: "Reload")?.profileID == StableID.profile("Default"))
        #expect(!text(toDefault.data).contains(#""profile": "safari""#))
        #expect(toDefault.config.rules.count == before.config.rules.count)
        // To another profile, by name.
        let games = try profile("Games", in: before)
        let toGames = try EditorSnapshot(data: ProfileEdits.delete(safari.id, reassign: .profile(games.id), in: before))
        #expect(toGames.rule(named: "Close Tab")?.profileID == games.id)
        #expect(text(toGames.data).contains(#""name": "Broken", "profile": "Games""#))
        // With its rules.
        let gone = try EditorSnapshot(data: ProfileEdits.delete(safari.id, reassign: .deleteRules, in: before))
        #expect(gone.entries.map(\.name) == ["Middle Click"])
        // A profile without rules goes without a choice.
        let empty = try EditorSnapshot(data: ProfileEdits.delete(games.id, reassign: .refuse, in: before))
        #expect(empty.config.profiles.map(\.name) == ["Default", "Safari"])
    }

    @Test func scopeSummariesAndActivity() throws {
        #expect(ProfilePresentation.summary(.global(exclude: [])) == "Global")
        #expect(ProfilePresentation.summary(.global(exclude: ["com.apple.Terminal"])) == "Global, except Terminal")
        #expect(
            ProfilePresentation.summary(.apps(include: ["com.apple.Safari", "com.apple.mail"]))
                == "Only in Safari and mail")
        #expect(ProfilePresentation.summary(.disableIn(apps: [])) == "No gestures in: no apps yet")
        #expect(
            ProfilePresentation.summary(.disableIn(apps: ["us.zoom.xos"]), appName: { _ in "Zoom" })
                == "No gestures in Zoom")
        let scope = ProfilePresentation.scope(.apps(include: ["a"]), adding: " b ")
        #expect(scope == .apps(include: ["a", "b"]))
        #expect(ProfilePresentation.scope(scope, adding: "a") == scope, "No duplicates")
        #expect(ProfilePresentation.scope(scope, removing: "a") == .apps(include: ["b"]))
        #expect(ProfilePresentation.scope(.disableIn, apps: ["x"]) == .disableIn(apps: ["x"]))

        let config = try snapshot(profilesConfig).config
        let rules = CompiledRuleSet(config: config)
        let safari = try #require(config.profiles.first { $0.name == "Safari" })
        let defaultProfile = try #require(config.profiles.first { $0.name == "Default" })
        let inSafari = rules.profileActivity(frontmost: "com.apple.Safari")
        #expect(ProfilePresentation.activity(of: safari, in: inSafari) == .active)
        #expect(ProfilePresentation.activity(of: defaultProfile, in: inSafari) == .active)
        let inMail = rules.profileActivity(frontmost: "com.apple.mail")
        #expect(ProfilePresentation.activity(of: safari, in: inMail) == .inactive)
        let games = try #require(config.profiles.first { $0.name == "Games" })
        #expect(ProfilePresentation.activity(of: games, in: inMail) == .off)
        var gamesOn = games
        gamesOn.enabled = true
        let blocked = ProfileActivity(app: "com.valve.steam", active: [], disabledBy: "Games")
        #expect(ProfilePresentation.activity(of: gamesOn, in: blocked) == .blocking)
    }

    @MainActor
    @Test func theModelCreatesRenamesAndDeletesProfiles() throws {
        let file = try TemporaryConfig(profilesConfig)
        defer { file.cleanUp() }
        let model = RuleEditorModel(store: ConfigStore(url: file.url))
        let created = try #require(model.createProfile(scope: .apps(include: ["com.apple.mail"])))
        #expect(created.name == "Profile 1")
        let renamed = try #require(model.updateProfile(created.id, ProfileChange(name: "Mail")))
        #expect(renamed.name == "Mail")
        #expect(model.updateProfile(renamed.id, ProfileChange(name: "Safari")) == nil)
        #expect(model.lastError?.contains("already named") == true)
        #expect(model.deleteProfile(renamed.id, reassign: .refuse))
        #expect(try file.read() == profilesConfig)
    }
}
// swiftlint:enable line_length
