// Experiment: does SMAppService.agent(plistName:) work for an ad-hoc signed application on this
// macOS? Run from inside a throw-away bundle built by tools/app-login-experiment.sh. It uses its own
// bundle identifier and job label, never those of the real application.
//
//   <bundle>/Contents/MacOS/LoginItemExperiment status | register | unregister
//   <bundle>/Contents/MacOS/LoginItemExperiment helper <marker file>     (what the job runs)
import Foundation
import ServiceManagement

let plistName = "local.driftglass.experiment.login.agent.plist"
let arguments = CommandLine.arguments

func name(_ status: SMAppService.Status) -> String {
    switch status {
    case .notRegistered: return "notRegistered"
    case .enabled: return "enabled"
    case .requiresApproval: return "requiresApproval"
    case .notFound: return "notFound"
    @unknown default: return "unknown(\(status.rawValue))"
    }
}

guard arguments.count >= 2 else {
    print("usage: LoginItemExperiment status|register|unregister|helper <marker>")
    exit(64)
}
switch arguments[1] {
case "helper":
    // The job itself: leave a marker that shows who started it, stay alive for a moment, exit.
    let marker = arguments.count > 2 ? arguments[2] : NSTemporaryDirectory() + "dg-login-experiment-marker"
    let text = "started pid \(getpid()) parent \(getppid()) at \(Date())\n"
    try? text.write(toFile: marker, atomically: true, encoding: .utf8)
    sleep(20)
    exit(0)
case "status":
    print("status: \(name(SMAppService.agent(plistName: plistName).status))")
case "register":
    let service = SMAppService.agent(plistName: plistName)
    do {
        try service.register()
        print("register: ok, status now \(name(service.status))")
    } catch {
        let e = error as NSError
        print("register: FAILED domain \(e.domain) code \(e.code): \(e.localizedDescription); status now \(name(service.status))")
        exit(1)
    }
case "unregister":
    let service = SMAppService.agent(plistName: plistName)
    do {
        try service.unregister()
        print("unregister: ok, status now \(name(service.status))")
    } catch {
        let e = error as NSError
        print("unregister: FAILED domain \(e.domain) code \(e.code): \(e.localizedDescription); status now \(name(service.status))")
        exit(1)
    }
default:
    print("unknown command \(arguments[1])")
    exit(64)
}
