import Foundation

/// Runs the work on all cores and keeps the order of the items.
func concurrentMap<Input: Sendable, Output: Sendable>(_ items: [Input], _ transform: @Sendable (Input) -> Output) -> [Output] {
    let box = ResultBox<Output>(items.count)
    DispatchQueue.concurrentPerform(iterations: items.count) { index in
        let value = transform(items[index])
        box.lock.withLock { box.values[index] = value }
    }
    return box.values.map { $0! }
}

private final class ResultBox<Value>: @unchecked Sendable {
    let lock = NSLock()
    var values: [Value?]
    init(_ count: Int) { values = Array(repeating: nil, count: count) }
}
