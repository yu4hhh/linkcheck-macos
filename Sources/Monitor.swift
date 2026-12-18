import AppKit
import Network

@MainActor
final class Monitor: NSObject {
    enum State {
        case checking, online(Snapshot, refreshing: Bool), noPath, sleeping
    }

    static let defaultInterval = Duration.seconds(60)

    private let pathMonitor = NWPathMonitor()
    private let check: @Sendable () async -> Snapshot
    private var loop: Task<Void, Never>?
    private var hasPath: Bool?
    private var sleeping = false
    private var snapshot: Snapshot?
    private(set) var interval: Duration
    private(set) var state = State.checking {
        didSet { onChange?(state) }
    }
    var onChange: ((State) -> Void)?

    init(check: @escaping @Sendable () async -> Snapshot = { await Prober().checkAll() },
         interval: Duration = .seconds(60)) {
        self.check = check
        self.interval = interval
    }

    func start() {
        let center = NSWorkspace.shared.notificationCenter
        center.addObserver(self, selector: #selector(willSleep), name: NSWorkspace.willSleepNotification, object: nil)
        center.addObserver(self, selector: #selector(didWake), name: NSWorkspace.didWakeNotification, object: nil)
        pathMonitor.pathUpdateHandler = { [weak self] path in
            let canAttempt = path.status != .unsatisfied
            Task { @MainActor in self?.pathChanged(canAttempt: canAttempt) }
        }
        pathMonitor.start(queue: .global(qos: .utility))
    }

    func stop() {
        loop?.cancel()
        pathMonitor.cancel()
        NSWorkspace.shared.notificationCenter.removeObserver(self)
    }

    func refresh() {
        guard !sleeping, hasPath != false else { return }
        switch state {
        case .online(_, refreshing: false): restart(after: .zero)
        default: break
        }
    }

    func recheckNow() {
        guard !sleeping, hasPath != false else { return }
        snapshot = nil
        restart(after: .milliseconds(300))
    }

    func updateInterval(_ newValue: Duration) {
        guard newValue != interval else { return }
        interval = newValue
        guard !sleeping, hasPath != false else { return }
        if case .online(_, refreshing: false) = state {
            restart(after: .zero)
        }
    }

    func pathChanged(canAttempt: Bool) {
        hasPath = canAttempt
        guard !sleeping else { return }
        snapshot = nil
        restart(after: canAttempt ? .milliseconds(700) : .zero)
    }

    @objc func willSleep() {
        sleeping = true
        loop?.cancel()
        snapshot = nil
        state = .sleeping
    }

    @objc func didWake() {
        sleeping = false
        hasPath = pathMonitor.currentPath.status != .unsatisfied
        restart(after: .milliseconds(700))
    }

    private func restart(after delay: Duration) {
        loop?.cancel()
        if hasPath == false {
            state = .noPath
            return
        }
        state = snapshot.map { .online($0, refreshing: true) } ?? .checking
        loop = Task { [weak self, check] in
            do {
                if delay > .zero { try await Task.sleep(for: delay, tolerance: .milliseconds(100)) }
                while !Task.isCancelled {
                    self?.showRefreshing()
                    let result = await check()
                    try Task.checkCancellation()
                    guard let self else { return }
                    self.snapshot = result
                    self.state = .online(result, refreshing: false)
                    let nextCheck = ContinuousClock.now.advanced(by: self.interval)
                    try await Task.sleep(until: nextCheck, tolerance: .seconds(3), clock: .continuous)
                }
            } catch is CancellationError {
                return
            } catch {
                assertionFailure("Unexpected clock error: \(error)")
            }
        }
    }

    private func showRefreshing() {
        if let snapshot { state = .online(snapshot, refreshing: true) }
    }
}
