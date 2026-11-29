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
              pictures: 20
            """)
        #expect(config.database == DatabaseParameters(
            name: "pictest", user: "sb", password: nil, host: "127.0.0.1", port: 5432))
        #expect(config.cacheSizes.tags == 10)
        #expect(config.cacheSizes.pictures == 20)
        #expect(config.cacheSizes.groups == 1000)  // default kept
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

    @Test func bundledDefaultTargetsTestDatabase() throws {
        let config = try AppConfiguration.load(searchPaths: [])
        #expect(config.database.name == "pictest")
    }
}

@Suite struct OrderingTests {
    @Test func picturePathsSortByCodePointLikePython() {
        // '4' (U+0034) < 'n' (U+006E), whatever the database collation says.
        #expect(Repository.codePointLess("/Volumes/npix/4.jpg", "/Volumes/npix/npix/a.jpg"))
        #expect(Repository.codePointLess("B", "a"))  // upper case first, like Python
    }

    @Test func noUnicodeNormalization() {
        let composed = "/x/\u{00E4}.jpg"     // ä as one scalar
        let decomposed = "/x/a\u{0308}.jpg"  // a + combining diaeresis (macOS NFD)
        // Swift's String treats these as equal; Python's str does not.
        #expect(composed == decomposed)
        #expect(Repository.codePointLess(decomposed, composed))
        #expect(!Repository.codePointLess(composed, decomposed))
    }
}

@Suite struct ModelTests {
    @Test func identityIsTheDatabaseID() {
        let a = Tag(id: 1, identifier: "x", description: nil, parentID: nil)
        let b = Tag(id: 1, identifier: "renamed", description: "d", parentID: 7)
        let c = Tag(id: 2, identifier: "x", description: nil, parentID: nil)
        #expect(a == b)
        #expect(a != c)
        #expect(Set([a, b, c]).count == 2)
    }
}
