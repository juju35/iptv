import Foundation

/// Prints in development builds only: nothing reaches a release build's console.
@inline(__always)
func debugLog(_ message: @autoclosure () -> String) {
    #if DEBUG
    print(message())
    #endif
}
