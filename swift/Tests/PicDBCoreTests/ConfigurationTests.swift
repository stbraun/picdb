import Foundation
import Testing
@testable import PicDBCore

@Suite struct ConfigurationTests {
    @Test func parsesDatabaseSectionLikePython() throws {
        let config = try AppConfiguration.parse("""
            db:
              user: sb
              name: pictest
              host: 127.0.0.1
              port: 5432
            cache:
              tags: 10
            """)
        #expect(config.database == DatabaseParameters(
            name: "pictest", user: "sb", password: nil, host: "127.0.0.1", port: 5432))
    }

    @Test func emptyPasswordAndHostMeanNotConfigured() throws {
        let config = try AppConfiguration.parse("""
            db: {user: sb, name: pictest, port: 5432, passwd: '', host: ''}
            """)
        #expect(config.database.password == nil)
        #expect(config.database.host == "127.0.0.1")
    }

    @Test func missingKeyIsReported() {
        #expect(throws: AppConfiguration.Error.self) {
            try AppConfiguration.parse("db: {user: sb, port: 5432}")
        }
    }

    @Test func passwordFallsBackToPGPASSWORD() {
        let configured = DatabaseParameters(name: "n", user: "u", password: "secret")
        let unset = DatabaseParameters(name: "n", user: "u")
        #expect(configured.effectivePassword(environment: ["PGPASSWORD": "env"]) == "secret")
        #expect(unset.effectivePassword(environment: ["PGPASSWORD": "env"]) == "env")
        #expect(unset.effectivePassword(environment: [:]) == nil)
    }
}

@Suite struct PasswordFileTests {
    private let app = DatabaseParameters(name: "npix", user: "picdb_app")  // 127.0.0.1:5432

    private func password(_ contents: String, for parameters: DatabaseParameters? = nil) -> String? {
        PasswordFile.password(for: parameters ?? app, inContents: contents)
    }

    @Test func firstMatchingLineWins() {
        let file = """
            # comment
            localhost:5432:*:picdb_app:viaLocalhost
            127.0.0.1:5432:mypics:picdb_app:otherDatabase
            127.0.0.1:5432:*:sb:otherUser
            127.0.0.1:*:npix:picdb_app:first
            *:*:*:*:second
            """
        #expect(password(file) == "first")
        #expect(password(file, for: DatabaseParameters(name: "x", user: "y", port: 5433))
                == "second")
    }

    @Test func hostsCompareAsWrittenLikeLibpq() {
        #expect(password("localhost:5432:*:*:pw") == nil)
        #expect(password("localhost:5432:*:*:pw",
                         for: DatabaseParameters(name: "n", user: "u", host: "localhost")) == "pw")
    }

    @Test func escapesAndColonsInThePassword() {
        #expect(password(#"127.0.0.1:5432:npix:picdb_app:a\:b\\c:d"#) == #"a:b\c:d"#)
        #expect(password("127.0.0.1:5432:np\\:ix:picdb_app:pw",
                         for: DatabaseParameters(name: "np:ix", user: "picdb_app")) == "pw")
        #expect(password("127.0.0.1:5432:npix:picdb_app:pw\r\n*:*:*:*:x") == "pw")  // CRLF
        #expect(password("127.0.0.1:5432:npix:picdb_app:\n*:*:*:*:x") == nil)  // empty: none
    }

    @Test func incompleteLinesAreSkipped() {
        #expect(password("127.0.0.1:5432:npix\n*:*:*:*:pw") == "pw")
    }

    private func file(_ contents: String, mode: Int) throws -> String {
        let path = FileManager.default.temporaryDirectory
            .appendingPathComponent("picdb-pgpass-\(UUID().uuidString)").path
        FileManager.default.createFile(atPath: path, contents: Data(contents.utf8),
                                       attributes: [.posixPermissions: mode])
        return path
    }

    @Test func fileComesAfterSettingsAndPGPASSWORD() throws {
        let path = try file("*:*:*:*:fromFile\n", mode: 0o600)
        defer { try? FileManager.default.removeItem(atPath: path) }
        let environment = ["PGPASSFILE": path]
        #expect(app.effectivePassword(environment: environment) == "fromFile")
        #expect(app.effectivePassword(environment: environment.merging(["PGPASSWORD": "env"]) { $1 })
                == "env")
        var configured = app
        configured.password = "keychain"
        #expect(configured.effectivePassword(environment: environment) == "keychain")
    }

    @Test func fileOthersMayReadIsIgnored() throws {
        let path = try file("*:*:*:*:fromFile\n", mode: 0o644)
        defer { try? FileManager.default.removeItem(atPath: path) }
        #expect(PasswordFile.password(for: app, inFileAt: path) == nil)
        #expect(PasswordFile.password(for: app, inFileAt: path + ".missing") == nil)
    }

    @Test func defaultFileIsInHome() {
        #expect(PasswordFile.path(environment: ["HOME": "/Users/x"]) == "/Users/x/.pgpass")
        #expect(PasswordFile.path(environment: ["HOME": "/Users/x", "PGPASSFILE": "/p"]) == "/p")
        #expect(PasswordFile.path(environment: [:]) == nil)
    }
}

@Suite struct OrderingTests {
    @Test func picturePathsSortByCodePointLikePython() {
        // '4' (U+0034) < 'n' (U+006E), whatever the database collation says.
        #expect(codePointLess("/Volumes/npix/4.jpg", "/Volumes/npix/npix/a.jpg"))
        #expect(codePointLess("B", "a"))  // upper case first, like Python
    }

    @Test func noUnicodeNormalization() {
        let composed = "/x/\u{00E4}.jpg"     // ä as one scalar
        let decomposed = "/x/a\u{0308}.jpg"  // a + combining diaeresis (macOS NFD)
        // Swift's String treats these as equal; Python's str does not.
        #expect(composed == decomposed)
        #expect(codePointLess(decomposed, composed))
        #expect(!codePointLess(composed, decomposed))
    }
}

@Suite struct ModelTests {
    @Test func identityIsTheIDEqualityIsTheValue() {
        let a = Tag(id: 1, identifier: "x", description: nil, parentID: nil)
        let renamed = Tag(id: 1, identifier: "renamed", description: "d", parentID: 7)
        // Same entry (id), but a changed value: SwiftUI must see a change.
        #expect(a.id == renamed.id)
        #expect(a != renamed)
        #expect(a == Tag(id: 1, identifier: "x"))
        let twin = Tag(id: 2, identifier: "x")  // same name, other parent/entry
        #expect(a != twin)
        #expect(Set([a, renamed, twin]).count == 3)
    }
}
