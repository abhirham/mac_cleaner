import XCTest
@testable import MacCleaner

final class ScanRuleCatalogTests: XCTestCase {
    func testDefaultRulesKeepReviewAndInformationalRulesUnselected() throws {
        let fixture = try ScannerFixture(testCase: self)
        let rules = ScanRuleCatalog.defaultRules(
            homeDirectory: fixture.homeDirectory,
            temporaryDirectory: fixture.temporaryDirectory,
            referenceDate: Date(timeIntervalSince1970: 1_700_000_000)
        )

        XCTAssertFalse(rules.isEmpty)

        for rule in rules where rule.category == .unusedReview {
            XCTAssertFalse(rule.defaultSelection, "\(rule.displayName) should require explicit review before cleaning.")

            if case .permanentDelete = rule.cleanupAction {
                XCTFail("\(rule.displayName) is a review rule and should not permanently delete.")
            }
        }

        for rule in rules where rule.risk == .informational || rule.cleanupAction == .informational {
            XCTAssertFalse(rule.defaultSelection, "\(rule.displayName) is informational and should not be selected.")
        }
    }

    func testDefaultRulesIncludeUnselectedTrashAsJunk() throws {
        let fixture = try ScannerFixture(testCase: self)
        let trashURL = fixture.homeDirectory.appending(path: ".Trash", directoryHint: .isDirectory)
        let rules = ScanRuleCatalog.defaultRules(
            homeDirectory: fixture.homeDirectory,
            temporaryDirectory: fixture.temporaryDirectory,
            referenceDate: Date(timeIntervalSince1970: 1_700_000_000)
        )

        let trashRule = try XCTUnwrap(rules.first { rule in
            rule.pathRoots.contains { $0.standardizedFileURL == trashURL.standardizedFileURL }
        })

        XCTAssertEqual(trashRule.category, .junk)
        XCTAssertFalse(trashRule.defaultSelection)
        XCTAssertEqual(trashRule.cleanupAction, .permanentDelete)
    }

    func testDefaultRulesUseFixtureHomeAndTemporaryDirectoriesForUserScopedRules() throws {
        let fixture = try ScannerFixture(testCase: self)
        let rules = ScanRuleCatalog.defaultRules(
            homeDirectory: fixture.homeDirectory,
            temporaryDirectory: fixture.temporaryDirectory,
            referenceDate: Date(timeIntervalSince1970: 1_700_000_000)
        )

        let flattenedRoots = rules.flatMap(\.pathRoots).map(\.standardizedFileURL.path)

        XCTAssertTrue(flattenedRoots.contains(fixture.homeDirectory.appending(path: "Library/Caches").standardizedFileURL.path))
        XCTAssertTrue(flattenedRoots.contains(fixture.homeDirectory.appending(path: "Library/Logs").standardizedFileURL.path))
        XCTAssertTrue(flattenedRoots.contains(fixture.homeDirectory.appending(path: "Downloads").standardizedFileURL.path))
        XCTAssertTrue(flattenedRoots.contains(fixture.temporaryDirectory.standardizedFileURL.path))
    }
}
