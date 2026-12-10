import CoreGraphics
import Foundation

// Private SkyLight symbols that read the Spaces layout. Declared here instead of in a C target so
// the app stays Swift-only; CoreGraphics re-exports them, so the linker resolves them there.
@_silgen_name("_CGSDefaultConnection")
func _CGSDefaultConnection() -> Int32

@_silgen_name("CGSCopyManagedDisplaySpaces")
func CGSCopyManagedDisplaySpaces(_ connection: Int32) -> CFArray

// Darwin notifications have no Swift module. The injected bundle listens for the name
// to refresh a bar that is already on screen.
@_silgen_name("notify_post")
private func notifyPostCString(_ name: UnsafePointer<CChar>) -> UInt32

func notifyPost(_ name: String) {
  name.withCString { _ = notifyPostCString($0) }
}
