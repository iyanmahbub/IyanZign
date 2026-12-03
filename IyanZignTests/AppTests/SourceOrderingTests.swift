//
//  SourceOrderingTests.swift
//  IyanZignTests
//
//  The source list is user data. Reordering must survive a relaunch, must keep
//  pinned sources pinned, and must not shuffle a list written before ranks
//  existed.
//

@testable import IyanZign
import XCTest

final class SourceOrderingTests: XCTestCase {
    private func source(
        _ name: String,
        addedAt: Date = Date(timeIntervalSince1970: 1_800_000_000),
        hidden: Bool = false,
        favorite: Bool = false,
        rank: Int? = nil
    ) -> IZSavedSource {
        IZSavedSource(
            url: URL(string: "https://example.invalid/\(name).json") ?? URL(fileURLWithPath: "/"),
            name: name,
            addedAt: addedAt,
            isHidden: hidden,
            isFavorite: favorite,
            rank: rank
        )
    }

    func testRankOrdersTheListAheadOfInsertionTime() {
        let later = source("later", addedAt: Date(timeIntervalSince1970: 1_800_000_100), rank: 0)
        let earlier = source("earlier", addedAt: Date(timeIntervalSince1970: 1_800_000_000), rank: 1)
        XCTAssertEqual(
            IZSourceOrdering.ordered([earlier, later]).map(\.name),
            ["later", "earlier"],
            "an explicit rank must win over insertion time"
        )
    }

    func testRecordsWithoutRanksKeepInsertionOrder() {
        let later = source("later", addedAt: Date(timeIntervalSince1970: 1_800_000_100))
        let earlier = source("earlier", addedAt: Date(timeIntervalSince1970: 1_800_000_000))
        XCTAssertEqual(
            IZSourceOrdering.ordered([later, earlier]).map(\.name),
            ["earlier", "later"]
        )
    }

    func testRankedSourcesComeBeforeUnrankedOnes() {
        let legacy = source("legacy", addedAt: Date(timeIntervalSince1970: 1_700_000_000))
        let ranked = source("ranked", addedAt: Date(timeIntervalSince1970: 1_900_000_000), rank: 5)
        XCTAssertEqual(
            IZSourceOrdering.ordered([legacy, ranked]).map(\.name),
            ["ranked", "legacy"],
            "a list that has been reordered keeps its order ahead of old records"
        )
    }

    func testPinnedSourcesSortAheadOfUnpinnedOnes() {
        let unpinned = source("unpinned", rank: 0)
        let pinned = source("pinned", rank: 9, favorite: true)
        XCTAssertEqual(
            IZSourceOrdering.ordered([unpinned, pinned]).map(\.name),
            ["pinned", "unpinned"]
        )
    }

    func testRankingAssignsConsecutivePositions() {
        let ranked = IZSourceOrdering.ranked([
            source("first", rank: 40),
            source("second", rank: 10),
            source("third")
        ])
        XCTAssertEqual(ranked.compactMap(\.rank), [0, 1, 2])
        XCTAssertEqual(ranked.map(\.name), ["first", "second", "third"])
    }

    func testRankSurvivesEncodingAndDecoding() throws {
        let original = source("kept", rank: 7)
        let data = try JSONEncoder().encode(original)
        let decoded = try JSONDecoder().decode(IZSavedSource.self, from: data)
        XCTAssertEqual(decoded.rank, 7)
        XCTAssertEqual(decoded, original)
    }

    func testRecordsWrittenBeforeRanksExistedStillDecode() throws {
        let json = """
        {
          "id": "6B29FC40-CA47-1067-B31D-00DD010662DA",
          "url": "https://example.invalid/legacy.json",
          "name": "legacy",
          "addedAt": 720000000,
          "isHidden": false,
          "isFavorite": true
        }
        """
        let decoded = try JSONDecoder().decode(IZSavedSource.self, from: Data(json.utf8))
        XCTAssertNil(decoded.rank, "a record written before ranks existed must still decode")
        XCTAssertTrue(decoded.isFavorite)
    }
}
