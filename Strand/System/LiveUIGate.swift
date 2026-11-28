import Foundation
import Combine
#if canImport(UIKit) && !os(watchOS)
import UIKit
#endif

// fork-perf: while the iOS app is in the background, UI-only live values still update and still reach every
// Combine subscriber (`$prop`), but they stop telling SwiftUI that the owner changed. One `objectWillChange` is sent
// when the app comes back (or when the gate is switched off). On macOS nothing is installed and the state stays
// `.active`, so behaviour there is unchanged.

/// Decides whether a gated property may emit `objectWillChange` now, and owes one flush for the ones it held back.
/// Main thread only (every gated property is written on the main queue).
final class LiveUIGate {

    enum State: Equatable { case active, inactive, background }

    /// UserDefaults key. Absent means the gate is ON; the Test Centre toggle only turns it off.
    static let disableKey = "fork.liveUIGate.off"

    /// The gate every `@UIGated` property consults. Tests replace it.
    static var current = LiveUIGate(disabled: UserDefaults.standard.bool(forKey: disableKey),
                                    note: { ForkEnergyCounters.shared.note($0) })

    /// The pure rule: hold the notice only while backgrounded, and only with the gate on.
    static func shouldEmit(state: State, disabled: Bool) -> Bool { disabled || state != .background }

    private(set) var state: State
    private(set) var disabled: Bool
    private let note: (ForkEnergyCounters.Counter) -> Void

    private final class Weak { weak var publisher: ObservableObjectPublisher?; init(_ p: ObservableObjectPublisher) { publisher = p } }
    private var pending: [ObjectIdentifier: Weak] = [:]

    init(state: State = .active, disabled: Bool = false, note: @escaping (ForkEnergyCounters.Counter) -> Void = { _ in }) {
        self.state = state
        self.disabled = disabled
        self.note = note
    }

    /// True while a notice is being held back.
    var isHolding: Bool { !Self.shouldEmit(state: state, disabled: disabled) }

    /// Number of owners that owe a flush.
    var pendingCount: Int { pending.count }

    /// Called by `@UIGated` before a write lands, in place of `@Published`'s own `objectWillChange.send()`.
    func willChange(_ owner: ObservableObjectPublisher) {
        if Self.shouldEmit(state: state, disabled: disabled) {
            owner.send()
        } else {
            pending[ObjectIdentifier(owner)] = Weak(owner)
            note(.uiGatedPublishes)
        }
    }

    func setState(_ new: State) {
        guard new != state else { return }
        state = new
        flushIfReleased()
    }

    func setDisabled(_ off: Bool) {
        guard off != disabled else { return }
        disabled = off
        flushIfReleased()
    }

    private func flushIfReleased() {
        guard Self.shouldEmit(state: state, disabled: disabled), !pending.isEmpty else { return }
        let owed = pending.values.compactMap(\.publisher)
        pending.removeAll()
        for publisher in owed {
            publisher.send()
            note(.uiGateFlushes)
        }
    }

    #if canImport(UIKit) && !os(watchOS)
    private static var installed = false

    /// Follows the app's lifecycle. Call once at launch. The initial state is read from UIKit, so an app launched in the
    /// background (BLE state restoration) starts gated.
    @MainActor
    static func installObservers() {
        guard !installed else { return }
        installed = true
        switch UIApplication.shared.applicationState {
        case .background: current.setState(.background)
        case .inactive: current.setState(.inactive)
        default: current.setState(.active)
        }
        let center = NotificationCenter.default
        center.addObserver(forName: UIApplication.didEnterBackgroundNotification, object: nil, queue: .main) { _ in
            current.setState(.background)
        }
        center.addObserver(forName: UIApplication.willEnterForegroundNotification, object: nil, queue: .main) { _ in
            current.setState(.inactive)
        }
        center.addObserver(forName: UIApplication.willResignActiveNotification, object: nil, queue: .main) { _ in
            if current.state != .background { current.setState(.inactive) }
        }
        center.addObserver(forName: UIApplication.didBecomeActiveNotification, object: nil, queue: .main) { _ in
            current.setState(.active)
        }
    }
    #endif
}

/// `@Published` for a value only the UI reads, with the same Combine behaviour (`$x` emits the current value on
/// subscription, and a sink runs before the new value lands) but whose `objectWillChange` notice goes through
/// `LiveUIGate`. Non-UI consumers keep subscribing to `$x` and receive every value, backgrounded or not.
@propertyWrapper
public struct UIGated<Value> {
    private var storage: Value
    private let subject: CurrentValueSubject<Value, Never>

    public init(wrappedValue: Value) {
        storage = wrappedValue
        subject = CurrentValueSubject(wrappedValue)
    }

    @available(*, unavailable, message: "@UIGated is only available on properties of classes")
    public var wrappedValue: Value {
        get { fatalError() }
        set { fatalError() }
    }

    public struct Publisher: Combine.Publisher {
        public typealias Output = Value
        public typealias Failure = Never
        fileprivate let subject: CurrentValueSubject<Value, Never>
        public func receive<S: Subscriber>(subscriber: S) where S.Input == Value, S.Failure == Never {
            subject.receive(subscriber: subscriber)
        }
    }

    public var projectedValue: Publisher { Publisher(subject: subject) }

    public static subscript<Owner: ObservableObject>(
        _enclosingInstance owner: Owner,
        wrapped wrappedKeyPath: ReferenceWritableKeyPath<Owner, Value>,
        storage storageKeyPath: ReferenceWritableKeyPath<Owner, Self>
    ) -> Value where Owner.ObjectWillChangePublisher == ObservableObjectPublisher {
        get { owner[keyPath: storageKeyPath].storage }
        set {
            LiveUIGate.current.willChange(owner.objectWillChange)
            owner[keyPath: storageKeyPath].subject.send(newValue)
            owner[keyPath: storageKeyPath].storage = newValue
        }
    }
}
