import Cocoa

let bundleID = Bundle.main.bundleIdentifier ?? "com.rayan.CmdX"
let currentPID = ProcessInfo.processInfo.processIdentifier
let runningSameApp = NSRunningApplication.runningApplications(withBundleIdentifier: bundleID)
    .filter { $0.processIdentifier != currentPID }

if !runningSameApp.isEmpty {
    DistributedNotificationCenter.default().postNotificationName(
        Notification.Name("com.rayan.CmdX.activateExistingInstance"),
        object: nil,
        userInfo: nil,
        deliverImmediately: true
    )
    exit(0)
}

let app = NSApplication.shared
app.setActivationPolicy(.accessory)
let delegate = AppDelegate()
app.delegate = delegate
app.run()
