import AppKit
import ServiceManagement

MainActor.assumeIsolated {
    let args = CommandLine.arguments
    if args.count > 2, args[1] == "--selftest" {
        SelfTest.run(output: args[2])
        exit(0)
    }
    if args.contains("--register-login-item") || args.contains("--unregister-login-item") {
        do {
            if args.contains("--register-login-item") { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
            print("Login item status:", SMAppService.mainApp.status.rawValue)
            exit(0)
        } catch {
            print("Login item error:", error.localizedDescription)
            exit(1)
        }
    }
    let app = NSApplication.shared
    let delegate = AppDelegate()
    app.delegate = delegate
    app.setActivationPolicy(.accessory)
    withExtendedLifetime(delegate) {
        app.run()
    }
}
