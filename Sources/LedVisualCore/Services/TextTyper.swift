import CoreGraphics
import Foundation

public enum TypingKeyAction: Equatable, Sendable {
    case returnKey
    case tabKey
    case unicode(String)
}

public enum TextTypingPlan {
    /// Breaks text into keystroke actions, normalizing CRLF/CR newlines to Return key events.
    public static func actions(for text: String) -> [TypingKeyAction] {
        guard !text.isEmpty else { return [] }
        let normalized = text
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")

        var result: [TypingKeyAction] = []
        result.reserveCapacity(normalized.count)

        for char in normalized {
            switch char {
            case "\n":
                result.append(.returnKey)
            case "\t":
                result.append(.tabKey)
            default:
                result.append(.unicode(String(char)))
            }
        }
        return result
    }

    /// Builds a sequence of keystroke actions across multiple input fields, separated by Tab key events.
    public static func actions(forFields fields: [String]) -> [TypingKeyAction] {
        guard !fields.isEmpty else { return [] }
        var result: [TypingKeyAction] = []
        for (index, field) in fields.enumerated() {
            if index > 0 {
                result.append(.tabKey)
            }
            result.append(contentsOf: actions(for: field))
        }
        return result
    }
}

public protocol KeyEventEmitting: Sendable {
    func emit(_ action: TypingKeyAction)
}

public struct CGEventKeyEmitter: KeyEventEmitting {
    private static let returnKeyCode: CGKeyCode = 0x24
    private static let tabKeyCode: CGKeyCode = 0x30

    public init() {}

    public func emit(_ action: TypingKeyAction) {
        let source = CGEventSource(stateID: .hidSystemState)
        switch action {
        case .returnKey:
            postVirtualKey(Self.returnKeyCode, source: source)
        case .tabKey:
            postVirtualKey(Self.tabKeyCode, source: source)
        case .unicode(let text):
            postUnicodeString(text, source: source)
        }
    }

    private func postVirtualKey(_ keyCode: CGKeyCode, source: CGEventSource?) {
        guard let down = CGEvent(keyboardEventSource: source, virtualKey: keyCode, keyDown: true),
              let up = CGEvent(keyboardEventSource: source, virtualKey: keyCode, keyDown: false) else {
            return
        }
        down.flags = []
        up.flags = []
        down.post(tap: .cghidEventTap)
        up.post(tap: .cghidEventTap)
    }

    private func postUnicodeString(_ text: String, source: CGEventSource?) {
        let utf16 = Array(text.utf16)
        guard !utf16.isEmpty,
              let down = CGEvent(keyboardEventSource: source, virtualKey: 0, keyDown: true),
              let up = CGEvent(keyboardEventSource: source, virtualKey: 0, keyDown: false) else {
            return
        }
        down.flags = []
        up.flags = []
        utf16.withUnsafeBufferPointer { buffer in
            guard let base = buffer.baseAddress else { return }
            down.keyboardSetUnicodeString(stringLength: buffer.count, unicodeString: base)
            up.keyboardSetUnicodeString(stringLength: buffer.count, unicodeString: base)
        }
        down.post(tap: .cghidEventTap)
        up.post(tap: .cghidEventTap)
    }
}

public actor TextTyper {
    public typealias Sleeper = @Sendable (Int) async throws -> Void

    private let emitter: any KeyEventEmitting
    private let sleepMs: Sleeper
    private var activeTask: Task<Void, Never>?

    public init(
        emitter: any KeyEventEmitting = CGEventKeyEmitter(),
        sleepMs: @escaping Sleeper = { ms in
            guard ms > 0 else { return }
            try await Task.sleep(for: .milliseconds(ms))
        }
    ) {
        self.emitter = emitter
        self.sleepMs = sleepMs
    }

    public func cancel() {
        activeTask?.cancel()
        activeTask = nil
    }

    public func typeText(
        _ text: String,
        charDelayMs: Int = 18,
        initialDelayMs: Int = 80
    ) async {
        await typeFields([text], charDelayMs: charDelayMs, initialDelayMs: initialDelayMs, tabDelayMs: charDelayMs)
    }

    public func typeFields(
        _ fields: [String],
        charDelayMs: Int = 18,
        initialDelayMs: Int = 80,
        tabDelayMs: Int = 80
    ) async {
        cancel()

        let actions = TextTypingPlan.actions(forFields: fields)
        guard !actions.isEmpty else { return }

        let clampedDelay = max(0, charDelayMs)
        let clampedInitialDelay = max(0, initialDelayMs)
        let clampedTabDelay = max(clampedDelay, tabDelayMs)

        let task = Task {
            do {
                if clampedInitialDelay > 0 {
                    try await sleepMs(clampedInitialDelay)
                }
                for (index, action) in actions.enumerated() {
                    try Task.checkCancellation()
                    emitter.emit(action)
                    if index < actions.count - 1 {
                        let delay = (action == .tabKey && fields.count > 1) ? clampedTabDelay : clampedDelay
                        if delay > 0 {
                            try await sleepMs(delay)
                        }
                    }
                }
            } catch is CancellationError {
                return
            } catch {
                return
            }
        }

        activeTask = task
        await task.value
    }
}
