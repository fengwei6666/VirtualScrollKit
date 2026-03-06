import Foundation

final class ScrollUpdateCoordinator {

    enum OperationType {
        case sequential   // Keep all operations in order.
        case coalescing   // Collapse same-identifier operations to the latest one.
    }

    private struct PendingOperation {
        let type: OperationType
        let identifier: String?
        let operation: () -> Void
    }

    private var isExecuting = false
    private var pendingOperations: [PendingOperation] = []

    func perform(type: OperationType = .sequential,
                 identifier: String? = nil,
                 _ operation: @escaping () -> Void) {
        // All state mutation must happen on the main thread to keep UI/data in sync.
        guard Thread.isMainThread else {
            DispatchQueue.main.async { [weak self] in
                self?.perform(type: type, identifier: identifier, operation)
            }
            return
        }

        if isExecuting {
            let pending = PendingOperation(type: type, identifier: identifier, operation: operation)
            switch type {
            case .sequential:
                pendingOperations.append(pending)
            case .coalescing:
                // Keep only the latest operation with the same semantic identifier.
                if let identifier = identifier {
                    pendingOperations.removeAll { $0.identifier == identifier }
                }
                pendingOperations.append(pending)
            }
            return
        }

        isExecuting = true
        operation()
        isExecuting = false

        if let next = pendingOperations.first {
            pendingOperations.removeFirst()
            perform(type: next.type, identifier: next.identifier, next.operation)
        }
    }

    func clearPending() {
        pendingOperations.removeAll(keepingCapacity: false)
    }
}
