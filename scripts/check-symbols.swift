import AppKit
import Foundation

// Checks SF Symbol names against the local system symbol set.
// `No symbol named 'figure.sleep' found in system symbol set` is a runtime log
// line that costs a build cycle to notice; this turns it into a pre-build check.
//
//   scripts/ios.sh symbols
var missing = 0
for name in CommandLine.arguments.dropFirst() {
    let exists = NSImage(systemSymbolName: name, accessibilityDescription: nil) != nil
    if !exists {
        missing += 1
        print("MISS \(name)")
    }
}
if missing == 0 {
    print("all symbol names resolve")
}
exit(missing == 0 ? 0 : 1)
