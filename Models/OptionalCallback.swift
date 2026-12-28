import Foundation

/// Optional UI event handlers can remain disconnected until the owning coordinator installs them.
enum OptionalCallback {
    static func ignore() {
        // No UI action has been registered.
    }

    static func ignore<Value>(_: Value) {
        // No consumer has been registered for the event.
    }
}
