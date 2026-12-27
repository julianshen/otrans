import XCTest
@testable import OTransCore

final class SceneTests: XCTestCase {
    typealias Node = MangaScene.Instance
    let band = MangaRect(x: 0, y: 0, w: 256, h: 256)
    let a = CGRect(x: 145, y: 12, width: 32, height: 60)
    let b = CGRect(x: 145, y: 98, width: 32, height: 60)
    func node(_ kind: Node.Kind, _ r: CGRect, empty: Bool = false) -> Node {
        Node(kind: kind, box: r, score: 1, grid: r,
             pixels: Array(repeating: empty ? 0 : 1, count: Int(r.width * r.height)))
    }

    func testPanelOwnershipDoesNotRequireForegroundInk() {
        let frame = node(.panel, band.rect, empty: true)
        XCTAssertEqual(frame.coverage(a, band: band), 0)
        XCTAssertEqual(SpeechLink.panel(containing: a, objects: [frame]), 0)
        XCTAssertNil(SpeechLink.panel(containing: a, objects: [frame, node(.panel, a)]))
        XCTAssertEqual(node(.bubble, a).coverage(a, band: band), 1)
        XCTAssertEqual(node(.bubble, a).coverage(b, band: band), 0)
    }

    func testAbstainWhenAmbiguous() {
        XCTAssertNil(SpeechLink.unique([(2, 0.94), (3, 0.9)], minimum: 0.7, gap: 0.15))
        XCTAssertNil(SpeechLink.unique([(1, 0.5)], minimum: 0.7, gap: 0.15))
        XCTAssertEqual(SpeechLink.unique([(2, 0.3), (3, 0.9)], minimum: 0.7, gap: 0.15), 3)
    }

    func layout(_ other: Int?, sameBubble: Bool = false, cross: Bool = false) -> MangaScene {
        let frame = CGRect(x: 0, y: 0, width: 256, height: 84)
        var nodes = [node(.bubble, sameBubble ? a.union(b) : a), node(.bubble, b),
                     node(.character, a.offsetBy(dx: -100, dy: 0)), node(.character, b.offsetBy(dx: -100, dy: 0))]
        nodes += cross ? [node(.panel, frame), node(.panel, frame.offsetBy(dx: 0, dy: 84))] : [node(.panel, band.rect)]
        return MangaScene(band: band, objects: nodes, words: [
            .init(box: a, bubble: 0, person: 2), .init(box: b, bubble: sameBubble ? 0 : 1, person: other)])
    }

    func testTwoBubblesNeedSeparateTextAndMasks() {
        let region = MangaRect(x: 145, y: 12, w: 32, h: 146)
        XCTAssertEqual(layout(2).split(region)?.map(\.h), [73, 73])
        XCTAssertNil(layout(3, sameBubble: true).split(region))
        XCTAssertNil(layout(nil).split(MangaRect(x: 145, y: 12, w: 32, h: 60)))
    }

    func testOnlyCompareCharactersInsideOnePanel() {
        let lines = [a,b].map { Dialogue(text: "例", box: $0.applying(.init(scaleX: 1/256, y: 1/256)), vertical: true) }
        func second(_ s: MangaScene) -> Dialogue { s.annotate(lines, size: band.rect.size)[1] }
        XCTAssertEqual(second(layout(2)).speakerCue, .sameVoice)
        XCTAssertEqual(second(layout(3)).speakerCue, .differentVoice)
        XCTAssertEqual(second(layout(nil)).speakerCue, .unknown)
        XCTAssertEqual(second(layout(3, cross: true)).speakerCue, .unknown)
        let linked = second(layout(2, sameBubble: true)).translated("譯")
        XCTAssertEqual(linked.speakerCue, .sharedBalloon)
        XCTAssertEqual(linked.characterID, 2)
        XCTAssertEqual(linked.bubbleID, 0)
    }
}
