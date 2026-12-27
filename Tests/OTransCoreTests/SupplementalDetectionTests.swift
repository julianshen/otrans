import XCTest

@testable import OTransCore

final class SupplementalDetectionTests: XCTestCase {
    func testSlowVisionKeepsEarlyResultsAndCannotPublishOnNextPage() async throws {
        let search = SupplementalDetection()
        let gate = DispatchSemaphore(value: 0)
        defer { gate.signal() }
        let finished = expectation(description: "old request returned")
        let clock = ContinuousClock()
        let start = clock.now
        let proposed = try await search.collect(limit: .milliseconds(100)) { output in
            output.yield([TextLine(text: "first", box: .zero, vertical: true)])
            _ = gate.wait(timeout: .now() + 3)
            output.yield([TextLine(text: "late", box: .zero, vertical: true)])
            finished.fulfill()
        }
        XCTAssertLessThan(start.duration(to: clock.now), .seconds(1))
        XCTAssertEqual(proposed.map(\.text), ["first"])
        let skip = try await search.collect { _ in XCTFail("must not queue behind slow work") }
        XCTAssertTrue(skip.isEmpty)
        gate.signal()
        await fulfillment(of: [finished], timeout: 1)
        var next = [TextLine]()
        for _ in 0..<50 {
            next = try await search.collect { $0.yield([TextLine(text: "next", box: .zero, vertical: true)]) }
            if !next.isEmpty { break }
            try await Task.sleep(for: .milliseconds(5))
        }
        XCTAssertEqual(next.map(\.text), ["next"])
    }

    func testCancellationDoesNotWaitForSynchronousRequest() async throws {
        let search = SupplementalDetection()
        let gate = DispatchSemaphore(value: 0)
        defer { gate.signal() }
        let started = expectation(description: "entered")
        let task = Task {
            try await search.collect(limit: .seconds(5)) { _ in
                started.fulfill()
                _ = gate.wait(timeout: .now() + 3)
            }
        }
        await fulfillment(of: [started], timeout: 1)
        let clock = ContinuousClock()
        let start = clock.now
        task.cancel()
        do {
            _ = try await task.value
            XCTFail("expected cancellation")
        } catch is CancellationError {}
        XCTAssertLessThan(start.duration(to: clock.now), .seconds(1))
    }
}
