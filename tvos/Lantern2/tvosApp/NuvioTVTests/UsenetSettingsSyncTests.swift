import Foundation
import Security
import XCTest
@testable import NuvioTV

final class UsenetSettingsSyncTests: XCTestCase {
    private var suiteName = ""
    private var store: UserDefaults!

    override func setUp() {
        super.setUp()
        suiteName = "usenet-settings-sync-\(UUID().uuidString)"
        store = UserDefaults(suiteName: suiteName)
    }

    override func tearDown() {
        store.removePersistentDomain(forName: suiteName)
        store = nil
        super.tearDown()
    }

    private func server(_ id: String, host: String = "news.example.test") -> UsenetSavedServer {
        UsenetSavedServer(id: id, name: "Provider \(id)", host: host, port: 563, useSSL: true,
                          username: "user-\(id)", connections: 20, isEnabled: true)
    }

    @MainActor
    func testMasterSwitchPreservesConfigurationAcrossProfilesAndRelaunch() throws {
        let otherName = suiteName + "-other"
        let other = try XCTUnwrap(UserDefaults(suiteName: otherName))
        defer { other.removePersistentDomain(forName: otherName) }
        var backup = server("b")
        backup.isEnabled = false
        backup.priority = 4
        UsenetSettings.setServers([server("a"), backup], store: store)
        UsenetSettings.setSpeedLimitMbps(50, store: store)
        UsenetSettings.setAutoFallback(true, store: store)
        let original = store.data(forKey: UsenetSettings.serversKey)
        XCTAssertTrue(UsenetSettings.isEnabled(store: store))
        UsenetSettings.setEnabled(false, store: store)
        let reopened = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        XCTAssertFalse(UsenetSettings.isEnabled(store: reopened))
        XCTAssertTrue(UsenetSettings.isEnabled(store: other))
        XCTAssertEqual(reopened.data(forKey: UsenetSettings.serversKey), original)
        let spec = UsenetStreamSpec(nzbURL: URL(string: "https://example.test/movie.nzb")!,
                                    servers: [server("addon").config(password: "")])
        XCTAssertTrue(UsenetSettings.servers(for: spec, store: reopened).isEmpty)
        UsenetSettings.setEnabled(true, store: reopened)
        XCTAssertEqual(UsenetSettings.servers(store: reopened).last, backup)
        XCTAssertEqual(UsenetSettings.speedLimitMbps(store: reopened), 50)
        XCTAssertTrue(UsenetSettings.autoFallback(store: reopened))
        XCTAssertFalse(UsenetSettings.syncObservedKeys.contains(UsenetSettings.enabledKey))
    }

    func testMasterSwitchFiltersCachedAndLocalUsenetOnly() {
        let rows = [UsenetStreamSpec(nzbURL: URL(string: "https://example.test/movie.nzb")!).url.absoluteString,
                    "http://127.0.0.1:4567/usenet/token/video.mkv", "https://example.test/movie.mp4"]
            .map { NuvioStream(url: $0, name: nil, description: nil, addonName: "Mixed") }
        let groups = [AddonStreamGroup(addonId: "mixed", displayName: "Mixed", streams: rows)]
        XCTAssertEqual(StreamsRepository.visibleGroups(groups, usenetEnabled: false).first?.streams.map(\.url),
                       [rows[2].url])
        XCTAssertEqual(StreamsRepository.visibleGroups(groups, usenetEnabled: true).first?.streams.count, 3)
        XCTAssertTrue(UsenetSettings.isIndexerPlugin(id: "example", name: "Usenet Direct"))
        XCTAssertFalse(UsenetSettings.isIndexerPlugin(id: "debrid", name: "Debrid"))
    }

    // MARK: Export

    func testNeverChosenLeavesTheAccountCopyAlone() {
        UsenetSettings.setServers([server("a")], store: store)
        XCTAssertNil(UsenetSettings.syncChoice(store: store))
        XCTAssertNil(UsenetSettingsSync.export(store: store, existing: nil) { _ in "secret" })
        let existing: [String: Any] = ["enabled": true, "servers": []]
        let kept = UsenetSettingsSync.export(store: store, existing: existing) { _ in "secret" }
        XCTAssertEqual(kept?["enabled"] as? Bool, true)
        XCTAssertNotNil(kept?["servers"])
    }

    func testOffKeepsOnlyTheChoice() throws {
        UsenetSettings.setServers([server("a")], store: store)
        UsenetSettings.setSyncChoice(false, store: store)
        let payload = try XCTUnwrap(UsenetSettingsSync.export(
            store: store, existing: ["enabled": true, "servers": [["id": "a"]]]) { _ in "secret" })
        XCTAssertEqual(payload.count, 1)
        XCTAssertEqual(payload["enabled"] as? Bool, false)
    }

    func testOnExportsServersAndSettingsWithoutReadingPasswords() throws {
        UsenetSettings.setServers([server("a"), server("b", host: "eu.example.test")], store: store)
        UsenetSettings.setProfile(.highThroughput, store: store)
        UsenetSettings.setPrefersOwnServers(true, store: store)
        UsenetSettings.setSpeedLimitMbps(50, store: store)
        UsenetSettings.setSyncChoice(true, store: store)
        let payload = try XCTUnwrap(UsenetSettingsSync.export(store: store, existing: nil) { _ in XCTFail("No secrets in exports"); return "" })
        XCTAssertEqual(payload["enabled"] as? Bool, true)
        XCTAssertEqual(payload["profile"] as? String, "highThroughput")
        XCTAssertEqual(payload["preferOwnServers"] as? Bool, true)
        XCTAssertEqual(payload["speedLimitMbps"] as? Int, 50)
        let servers = try XCTUnwrap(payload["servers"] as? [[String: Any]])
        XCTAssertEqual(servers.map { $0["id"] as? String }, ["a", "b"])
        XCTAssertTrue(servers.allSatisfy { $0["password"] == nil })
        XCTAssertEqual(servers.last?["host"] as? String, "eu.example.test")
        // The account stores JSON.
        XCTAssertTrue(JSONSerialization.isValidJSONObject(payload))
    }

    // MARK: Import

    func testImportBringsServersPasswordsAndTheChoiceBack() throws {
        let source = UserDefaults(suiteName: "\(suiteName)-source")!
        defer { source.removePersistentDomain(forName: "\(suiteName)-source") }
        UsenetSettings.setServers([server("a"), server("b")], store: source)
        UsenetSettings.setProfile(.lowMemory, store: source)
        UsenetSettings.setSpeedLimitMbps(25, store: source)
        UsenetSettings.setSyncChoice(true, store: source)
        var exported = try XCTUnwrap(UsenetSettingsSync.export(store: source, existing: nil) { _ in "" })
        // Simulate the legacy account payload that included passwords.
        var legacy = try XCTUnwrap(exported["servers"] as? [[String: Any]])
        legacy[0]["password"] = "pw-a"
        legacy[1]["password"] = "pw-b"
        exported["servers"] = legacy
        // Through JSON, as the account returns it.
        let remote = try XCTUnwrap(JSONSerialization.jsonObject(
            with: JSONSerialization.data(withJSONObject: exported)) as? [String: Any])

        var saved: [String: String] = [:]
        var removed: [String] = []
        UsenetSettings.setServers([server("old")], store: store)
        UsenetSettingsSync.importPayload(
            remote, store: store,
            savePassword: { saved[$1] = $0 },
            removePassword: { removed.append($0) })

        XCTAssertEqual(UsenetSettings.servers(store: store).map(\.id), ["a", "b"])
        var first = server("a")
        first.priority = 1   // saved before priorities: its place in the list
        XCTAssertEqual(UsenetSettings.servers(store: store).first, first)
        XCTAssertEqual(saved, ["a": "pw-a", "b": "pw-b"])
        XCTAssertEqual(removed, ["old"])
        XCTAssertEqual(UsenetSettings.profile(store: store), .lowMemory)
        XCTAssertEqual(UsenetSettings.speedLimitMbps(store: store), 25)
        XCTAssertEqual(UsenetSettings.syncChoice(store: store), true)
    }

    func testImportOfOffTurnsTheChoiceOffAndKeepsLocalServers() {
        UsenetSettings.setServers([server("a")], store: store)
        UsenetSettings.setSyncChoice(true, store: store)
        UsenetSettingsSync.importPayload(
            ["enabled": false], store: store,
            savePassword: { _, _ in XCTFail("no password expected") },
            removePassword: { _ in XCTFail("no removal expected") })
        XCTAssertEqual(UsenetSettings.syncChoice(store: store), false)
        XCTAssertEqual(UsenetSettings.servers(store: store).map(\.id), ["a"])
    }

    func testNothingInTheAccountChangesNothing() {
        UsenetSettings.setServers([server("a")], store: store)
        UsenetSettingsSync.importPayload(
            nil, store: store,
            savePassword: { _, _ in XCTFail("no password expected") },
            removePassword: { _ in XCTFail("no removal expected") })
        XCTAssertNil(UsenetSettings.syncChoice(store: store))
        XCTAssertEqual(UsenetSettings.servers(store: store).map(\.id), ["a"])
    }

    func testAnEmptyPasswordRemovesTheSavedOne() {
        var removed: [String] = []
        UsenetSettingsSync.importPayload(
            ["enabled": true, "servers": [["id": "a", "host": "news.example.test", "port": 119, "password": ""]]],
            store: store,
            savePassword: { _, _ in XCTFail("no password expected") },
            removePassword: { removed.append($0) })
        XCTAssertEqual(removed, ["a"])
        let imported = UsenetSettings.servers(store: store)
        XCTAssertEqual(imported.map(\.port), [119])
        XCTAssertEqual(imported.first?.isEnabled, true)
    }

    func testAPasswordChangeIsVisibleToTheSync() {
        let before = store.integer(forKey: UsenetSettings.credentialsRevisionKey)
        let id = UUID().uuidString
        defer { UsenetCredentialStore.remove(forServerID: id, profileScope: "default") }
        XCTAssertTrue(UsenetSettings.upsert(server(id), password: "secret", store: store))
        XCTAssertEqual(store.integer(forKey: UsenetSettings.credentialsRevisionKey), before + 1)
        XCTAssertTrue(UsenetSettings.syncObservedKeys.contains(UsenetSettings.credentialsRevisionKey))
        XCTAssertTrue(UsenetSettings.syncObservedKeys.contains(UsenetSettings.syncToAccountKey))
    }

    func testMetadataRefreshPreservesPasswordOnlyForSameDestination() throws {
        var record = server("a")
        record.lastSuccess = Date(timeIntervalSince1970: 100)
        UsenetSettings.setServers([record], store: store)
        UsenetSettings.setSyncChoice(true, store: store)
        var payload = try XCTUnwrap(UsenetSettingsSync.export(store: store, existing: nil) { _ in "" })
        var removed = [String]()
        func refresh() {
            UsenetSettingsSync.importPayload(payload, store: store,
                savePassword: { _, _ in XCTFail("Unexpected password change") },
                removePassword: { removed.append($0) })
        }
        refresh()
        XCTAssertTrue(removed.isEmpty)
        XCTAssertEqual(UsenetSettings.servers(store: store).first?.lastSuccess, record.lastSuccess)
        var rows = try XCTUnwrap(payload["servers"] as? [[String: Any]])
        rows[0]["host"] = "different.example.test"
        payload["servers"] = rows
        refresh()
        XCTAssertEqual(removed, ["a"])
        XCTAssertNil(UsenetSettings.servers(store: store).first?.lastSuccess)
    }

    func testIndependentChecksAndSanitizedFailures() async {
        let config = server("a").config(password: "fixture-only")
        let provider = await UsenetServiceCheck.provider(config) { supplied in
            XCTAssertEqual(supplied, config)
        }
        let indexer = await UsenetServiceCheck.indexer { throw NewsError.quota }
        XCTAssertTrue(provider.succeeded)
        XCTAssertFalse(indexer.succeeded)
        XCTAssertEqual(indexer.message, NewsError.quota.rawValue)
        let empty = await UsenetServiceCheck.indexer { "Authenticated search returned no matches" }
        XCTAssertTrue(empty.succeeded)
        let failures: [UsenetNNTPError] = [.authenticationFailed(481), .timeout, .badGreeting(400),
                                           .protocolError("fixture-only"), .connectionFailed("fixture-only")]
        var messages: Set<String> = []
        for failure in failures {
            let result = await UsenetServiceCheck.provider(config) { _ in throw failure }
            XCTAssertFalse(result.succeeded)
            XCTAssertFalse(result.message.contains("fixture-only"))
            messages.insert(result.message)
        }
        XCTAssertEqual(messages.count, failures.count)
        let login = await UsenetServiceCheck.indexer { throw NewsError.key }
        XCTAssertFalse(login.succeeded)
        XCTAssertNotEqual(login.message, indexer.message)
    }

    func testManagedProvidersUseProfileKeychainAndRespectDisconnects() throws {
        let first = UUID().uuidString, other = UUID().uuidString
        let primary = ProfileSettings.store(for: first)
        let secondary = ProfileSettings.store(for: other)
        defer {
            for (scope, defaults) in [(first, primary), (other, secondary)] {
                for item in UsenetSettings.servers(store: defaults) {
                    UsenetCredentialStore.remove(forServerID: item.id, profileScope: scope)
                }
                defaults.removePersistentDomain(forName: "nuvio.tv.profile.settings.\(scope)")
            }
        }
        try UsenetSettings.savePreset(user: "tester", password: "fixture-only", profile: first, replacing: false)
        try UsenetSettings.savePreset(user: "tester", password: "stale", profile: first, replacing: false)
        let saved = UsenetSettings.servers(store: primary)
        XCTAssertEqual(saved.count, 1)
        var item = try XCTUnwrap(saved.first)
        XCTAssertTrue(UsenetCredentialStore.password(forServerID: item.id, profileScope: other).isEmpty)
        XCTAssertFalse(String(decoding: try XCTUnwrap(primary.data(forKey: UsenetSettings.serversKey)), as: UTF8.self)
            .contains("fixture-only"))
        let spec = UsenetStreamSpec(nzbURL: URL(string: "ember-nzb://fixture/release")!)
        XCTAssertTrue(UsenetSettings.servers(for: spec, store: secondary).isEmpty)
        XCTAssertEqual(UsenetSettings.servers(for: spec, store: primary).first?.password, "fixture-only")
        item.isEnabled = false
        XCTAssertTrue(UsenetSettings.upsert(item, password: nil, store: primary))
        XCTAssertTrue(UsenetSettings.servers(for: spec, store: primary).isEmpty)
        try UsenetSettings.removePreset(profile: first)
        try UsenetSettings.savePreset(user: "tester", password: "stale", profile: first, replacing: false)
        XCTAssertTrue(UsenetSettings.servers(store: primary).isEmpty)
        XCTAssertTrue(UsenetCredentialStore.password(forServerID: item.id, profileScope: first).isEmpty)
    }

    func testLegacyQuickSetupMigratesOnceAndIndexerChangesStayInTheirProfile() throws {
        let profile = UUID().uuidString, other = UUID().uuidString
        let defaults = ProfileSettings.store(for: profile)
        defer {
            for server in UsenetSettings.servers(store: defaults) {
                UsenetCredentialStore.remove(forServerID: server.id, profileScope: profile)
            }
            defaults.removePersistentDomain(forName: "nuvio.tv.profile.settings.\(profile)")
            SecItemDelete(NewsAccount.query(profile) as CFDictionary)
        }
        let legacy = NewsAccount(user: "fixture", password: "fixture-pass", apiKey: "fixture-key")
        var query = NewsAccount.query(profile)
        query[kSecValueData as String] = try JSONEncoder().encode(legacy)
        XCTAssertEqual(SecItemAdd(query as CFDictionary, nil), errSecSuccess)
        var entries = try NewsAccount.indexers(profile)
        XCTAssertEqual(entries.count, 1)
        XCTAssertEqual(try NewsAccount.indexers(profile), entries)
        XCTAssertEqual(UsenetSettings.servers(store: defaults).count, 1)
        XCTAssertTrue(try NewsAccount.indexers(other).isEmpty)
        var custom = NewsIndexer(name: "Fixture", endpoint: "https://example.invalid/api", apiKey: "synthetic-key")
        custom.lastSuccess = Date(timeIntervalSince1970: 200)
        entries.append(custom)
        try NewsAccount.saveIndexers(entries, profile: profile)
        XCTAssertEqual(try NewsAccount.indexers(profile), entries)
        XCTAssertThrowsError(try NewsAccount.saveIndexers(entries + [custom], profile: profile))
        custom.enabled = false
        try NewsAccount.saveIndexers([custom], profile: profile)
        XCTAssertFalse(try NewsAccount.isEnabled(profile))
        XCTAssertEqual(try NewsAccount.indexers(profile), [custom])
        try NewsAccount.saveIndexers([], profile: profile)
        XCTAssertTrue(try NewsAccount.indexers(profile).isEmpty)
        XCTAssertTrue(try NewsAccount.indexers(other).isEmpty)
    }

    func testHostsExcludeEmbeddedCredentialsAndQueryParameters() {
        XCTAssertTrue(UsenetSavedServer.validHost("news.example.test"))
        XCTAssertFalse(UsenetSavedServer.validHost("nntps://alice:password@news.example.test"))
        XCTAssertFalse(UsenetSavedServer.validHost("news.example.test?apikey=not-real"))
    }
}

extension UsenetSettingsSyncTests {
    func testIndexerValidationAndSanitizedErrors() throws {
        for invalid in ["http://example.test/api", "https://user:pass@example.test/api",
                        "https://example.test/api?apikey=fixture", "https://example.test/api#fragment"] {
            XCTAssertThrowsError(try NewsIndexer(endpoint: invalid, apiKey: "fixture-key").validate())
        }
        for (response, expected) in [
            ("<error code=\"100\" description=\"secret\"/>", NewsError.key),
            ("<error code=\"429\" description=\"secret\"/>", .quota),
            ("<html>secret</html>", .format), ("<rss/>", .format)
        ] {
            XCTAssertThrowsError(try NewsXML.parse(Data(response.utf8), nzb: false)) {
                XCTAssertEqual($0 as? NewsError, expected)
            }
        }
    }

    @MainActor
    func testFamilyServiceProvisioning() async throws {
        // Exercise a fresh profile without logging credentials or requesting an NZB.
        let previous = ProfileSettings.activeProfileID
        let profile = UUID().uuidString
        ProfileSettings.setActiveProfile(profile)
        let store = ProfileSettings.current
        defer {
            try? NewsAccount.save(nil, profile)
            SecItemDelete(NewsAccount.query(profile) as CFDictionary)
            store.removePersistentDomain(forName: "nuvio.tv.profile.settings.\(profile)")
            if let previous { ProfileSettings.setActiveProfile(previous) } else { ProfileSettings.clearActiveProfile() }
        }
        // A saved Live TV guide is independent of automatic Usenet provisioning.
        guard NewsAccount.familyPreset != nil else {
            XCTAssertTrue(try NewsAccount.indexers(profile).isEmpty)
            XCTAssertTrue(UsenetSettings.configuredServers(store: store).isEmpty)
            let fixture = NewsAccount(user: "fixture", password: "fixture-pass", apiKey: "fixture-key")
            try NewsAccount.save(fixture, profile)
            let entries = try NewsAccount.indexers(profile)
            XCTAssertEqual(entries.count, 1)
            let server = try XCTUnwrap(UsenetSettings.configuredServers(store: store).first)
            UsenetSettings.setEnabled(false, store: store)
            ProfileSettings.clearActiveProfile()
            ProfileSettings.setActiveProfile(profile)
            XCTAssertFalse(UsenetSettings.isEnabled())
            UsenetSettings.setEnabled(true)
            XCTAssertTrue(try NewsAccount.indexers(profile) == entries)
            XCTAssertTrue(UsenetSettings.configuredServers().first == server)
            XCTAssertTrue(server.password == fixture.password)
            return
        }
        XCTAssertTrue(LanternLineup.installed)
        XCTAssertTrue(ManagedSource.enabled(for: profile) == [.news])
        let first = try NewsAccount.indexers(profile)
        XCTAssertEqual(first.count, 1)
        let servers = UsenetSettings.configuredServers(store: store)
        XCTAssertEqual(servers.count, 1)
        guard let server = servers.first, let entry = first.first else { return }
        let login = await UsenetServiceCheck.provider(server)
        XCTAssertTrue(login.succeeded, login.message)
        let search = await UsenetServiceCheck.indexer { try await entry.check() }
        XCTAssertTrue(search.succeeded, search.message)
        ProfileSettings.clearActiveProfile()
        ProfileSettings.setActiveProfile(profile)
        XCTAssertTrue(try NewsAccount.indexers(profile) == first)
        XCTAssertEqual(UsenetSettings.configuredServers(store: store).count, 1)
        try NewsAccount.save(nil, profile)
        XCTAssertTrue(try NewsAccount.indexers(profile).isEmpty)
        XCTAssertTrue(UsenetSettings.configuredServers(store: store).isEmpty)
    }
}
