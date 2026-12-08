// Test helper: posts one distributed notification by name.
// Used with DRIFTGLASS_TEST_LOCK_SUFFIX to exercise the agent's lock handling without locking the
// screen: the agent then listens for "com.apple.screenIsLocked<suffix>", which no other program
// observes. Never post the real "com.apple.screenIsLocked" with it.
//
//   tools/with-build-lock.sh swiftc Experiments/post-notification.swift -o <scratch>/post-notification
//   <scratch>/post-notification com.apple.screenIsLocked.driftglass-test
import Foundation

guard CommandLine.arguments.count == 2 else {
    FileHandle.standardError.write(Data("usage: post-notification <name>\n".utf8))
    exit(64)
}
let name = CommandLine.arguments[1]
guard name != "com.apple.screenIsLocked", name != "com.apple.screenIsUnlocked" else {
    FileHandle.standardError.write(Data("refusing to post the real lock notification\n".utf8))
    exit(64)
}
DistributedNotificationCenter.default().postNotificationName(Notification.Name(name), object: nil, userInfo: nil, deliverImmediately: true)
// Give the notification server a moment to take it before the process ends.
RunLoop.current.run(until: Date().addingTimeInterval(0.2))
