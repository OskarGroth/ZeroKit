import Foundation

/// Single snapshot entry in a `ZeroKitUndoStack`.
/// Compatibility aliases for undo stack types.
public typealias ZeroKitUndoEntry<State: Equatable & Sendable> = UndoEntry<State>
public typealias ZeroKitUndoStack<State: Equatable & Sendable> = UndoStack<State>

public struct UndoEntry<State: Equatable & Sendable>: Equatable, Sendable {
    public var state: State
    public var label: String
    public var timestamp: Double?
    public var coalesceKey: String?

    public init(state: State, label: String, timestamp: Double? = nil, coalesceKey: String? = nil) {
        self.state = state
        self.label = label
        self.timestamp = timestamp
        self.coalesceKey = coalesceKey
    }
}

/// Platform-pure bounded undo/redo history stack with time-window coalescing for continuous drags/sliders.
public struct UndoStack<State: Equatable & Sendable>: Sendable {
    public private(set) var current: State
    public private(set) var undoStack: [ZeroKitUndoEntry<State>] = []
    public private(set) var redoStack: [ZeroKitUndoEntry<State>] = []
    public let maxDepth: Int
    public let coalesceWindowSeconds: Double

    public init(
        initial: State,
        maxDepth: Int = 100,
        coalesceWindowSeconds: Double = 0.45
    ) {
        self.current = initial
        self.maxDepth = max(1, maxDepth)
        self.coalesceWindowSeconds = max(0, coalesceWindowSeconds)
    }

    public var canUndo: Bool { !undoStack.isEmpty }
    public var canRedo: Bool { !redoStack.isEmpty }
    public var undoLabel: String? { undoStack.last?.label }
    public var redoLabel: String? { redoStack.last?.label }
    public var undoCount: Int { undoStack.count }
    public var redoCount: Int { redoStack.count }

    /// Records a state transition onto the undo stack, optionally coalescing continuous drags sharing `coalesceKey`
    /// within `coalesceWindowSeconds`. When `timestamp` is omitted, `ProcessInfo.processInfo.systemUptime` is used.
    public mutating func record(
        _ newState: State,
        label: String,
        coalesceKey: String? = nil,
        timestamp: Double? = nil
    ) {
        guard newState != current else { return }
        redoStack.removeAll(keepingCapacity: true)
        let now = timestamp ?? ProcessInfo.processInfo.systemUptime

        if let key = coalesceKey,
           let lastIdx = undoStack.indices.last,
           undoStack[lastIdx].coalesceKey == key,
           let lastTs = undoStack[lastIdx].timestamp,
           (now - lastTs) >= 0,
           (now - lastTs) <= coalesceWindowSeconds {
            if newState == undoStack[lastIdx].state {
                // Drag returned to exact pre-drag state — drop the no-op checkpoint cleanly.
                undoStack.removeLast()
            } else {
                undoStack[lastIdx].timestamp = now
                undoStack[lastIdx].label = label
            }
            current = newState
            return
        }

        undoStack.append(ZeroKitUndoEntry(
            state: current,
            label: label,
            timestamp: now,
            coalesceKey: coalesceKey
        ))
        if undoStack.count > maxDepth {
            undoStack.removeFirst(undoStack.count - maxDepth)
        }
        current = newState
    }

    /// Ends any active coalescing window so the next `record` starts a fresh undo step.
    public mutating func sealCoalescingBoundary() {
        if let lastIdx = undoStack.indices.last {
            undoStack[lastIdx].coalesceKey = nil
        }
    }

    /// Reverts `current` to the previous checkpoint, returning the restored state or `nil` if empty.
    @discardableResult
    public mutating func undo() -> State? {
        guard let entry = undoStack.popLast() else { return nil }
        // Seal the newly exposed top checkpoint so subsequent edits never coalesce across an undo boundary.
        sealCoalescingBoundary()
        redoStack.append(ZeroKitUndoEntry(state: current, label: entry.label))
        current = entry.state
        return current
    }

    /// Re-applies the most recently undone checkpoint, returning the restored state or `nil` if empty.
    @discardableResult
    public mutating func redo() -> State? {
        guard let entry = redoStack.popLast() else { return nil }
        undoStack.append(ZeroKitUndoEntry(state: current, label: entry.label))
        if undoStack.count > maxDepth {
            undoStack.removeFirst(undoStack.count - maxDepth)
        }
        current = entry.state
        return current
    }

    /// Replaces `current` and clears both undo and redo stacks.
    public mutating func reset(to state: State) {
        current = state
        undoStack.removeAll(keepingCapacity: true)
        redoStack.removeAll(keepingCapacity: true)
    }
}
