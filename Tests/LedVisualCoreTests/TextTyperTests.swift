import Foundation
import XCTest
@testable import LedVisualCore

private final class RecordingEmitter: KeyEventEmitting, @unchecked Sendable {
    private let lock = NSLock()
    private(set) var actions: [TypingKeyAction] = []

    func emit(_ action: TypingKeyAction) {
        lock.lock()
        actions.append(action)
        lock.unlock()
    }
}

final class TextTyperTests: XCTestCase {
    func testPlanNormalizesNewlinesAndTabs() {
        let actions = TextTypingPlan.actions(for: "a\r\nb\rc\té")
        XCTAssertEqual(actions, [
            .unicode("a"),
            .returnKey,
            .unicode("b"),
            .returnKey,
            .unicode("c"),
            .tabKey,
            .unicode("é")
        ])
    }

    func testPlanHandlesEmptyString() {
        XCTAssertEqual(TextTypingPlan.actions(for: ""), [])
    }

    func testTextTyperEmitsAllActionsInOrder() async {
        let emitter = RecordingEmitter()
        let typer = TextTyper(emitter: emitter, sleepMs: { _ in })

        await typer.typeText("Hi\n42", charDelayMs: 10, initialDelayMs: 0)

        XCTAssertEqual(emitter.actions, [
            .unicode("H"),
            .unicode("i"),
            .returnKey,
            .unicode("4"),
            .unicode("2")
        ])
    }

    func testTextTyperStopsOnCancellation() async {
        let emitter = RecordingEmitter()
        let typer = TextTyper(emitter: emitter, sleepMs: { ms in
            try await Task.sleep(for: .milliseconds(ms))
        })

        let task = Task {
            await typer.typeText("abcdefghij", charDelayMs: 40, initialDelayMs: 0)
        }
        try? await Task.sleep(for: .milliseconds(55))
        task.cancel()
        await typer.cancel()
        await task.value

        XCTAssertLessThan(emitter.actions.count, 10)
    }

    func testTypeFieldsInsertsTabBetweenFields() async {
        let emitter = RecordingEmitter()
        let typer = TextTyper(emitter: emitter, sleepMs: { _ in })

        await typer.typeFields(["AB", "CD", "E"], charDelayMs: 5, initialDelayMs: 0, tabDelayMs: 20)

        XCTAssertEqual(emitter.actions, [
            .unicode("A"),
            .unicode("B"),
            .tabKey,
            .unicode("C"),
            .unicode("D"),
            .tabKey,
            .unicode("E")
        ])
    }
}
