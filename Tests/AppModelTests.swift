import AppKit
import Foundation

// No input monitoring or real power changes: all helper requests stay in memory.
final class FakeHelper {
    private let lock = NSLock()
    private var unavailable = true
    private var active = false
    private var token: String?
    private var actions: [String] = []

    func configure(unavailable: Bool = false, active: Bool = false) {
        lock.lock(); defer { lock.unlock() }
        self.unavailable = unavailable
        self.active = active
    }
    func count(_ action: String) -> Int {
        lock.lock(); defer { lock.unlock() }
        return actions.filter { $0 == action }.count
    }
    func call(_ request: HelperRequest) throws -> HelperResponse {
        lock.lock(); defer { lock.unlock() }
        actions.append(request.action)
        if unavailable { throw CapsError.message("Test connection unavailable") }
        if request.action == "start" { active = true; token = request.token }
        if request.action == "stop" { active = false; token = nil }
        return HelperResponse(ok: true, active: active, remaining: active ? 1800 : 0,
                              duration: active ? 1800 : 0, message: "Test status",
                              ownerToken: token, originalDisabled: false)
    }
}

@main
enum AppModelTests {
    static var checks = 0
    static func expect(_ value: @autoclosure () -> Bool, _ label: String) {
        checks += 1
        if !value() { fatalError("FAIL: \(label)") }
    }
    static func wait(_ label: String, until condition: () -> Bool) {
        let deadline = Date().addingTimeInterval(5)
        while !condition() && Date() < deadline {
            _ = RunLoop.main.run(mode: .default, before: Date().addingTimeInterval(0.01))
        }
        expect(condition(), label)
    }
    static func main() {
        _ = NSApplication.shared
        let helper = FakeHelper()
        let model = AwakeModel(monitorInputs: false, callHelper: helper.call)
        defer { model.shutdown() }

        // This was the hang: a key arrives after a transient failed status check.
        model.toggle(allowSetup: false)
        wait("disconnected key press completes without a modal") { !model.busy }
        expect(!model.ready && model.error != nil, "connection failure is visible")
        expect(NSApp.modalWindow == nil, "no setup alert from global key")

        helper.configure()
        model.toggle(allowSetup: false)
        wait("next key reconnects and starts") { !model.busy && model.active }
        expect(model.ready && model.error == nil, "recovery clears failure")
        expect(helper.count("start") == 1, "one start per key")

        model.toggle(allowSetup: false)
        wait("next key stops") { !model.busy && !model.active }
        expect(helper.count("stop") == 1, "stop reaches helper")

        // The helper may have restarted while the app still displays AWAKE.
        helper.configure(active: false)
        model.active = true
        model.ready = false
        model.toggle(allowSetup: false)
        wait("stale active UI uses fresh helper status") { !model.busy && model.active }
        expect(helper.count("start") == 2, "restarted helper starts instead of stale stop")

        helper.configure(active: true)
        model.active = false
        model.toggle(allowSetup: false)
        wait("stale inactive UI stops existing session") { !model.busy && !model.active }
        expect(helper.count("stop") == 2, "fresh active session stops")

        model.busy = true
        let starts = helper.count("start")
        model.toggle(allowSetup: false)
        model.setup()
        model.uninstallHelper()
        expect(model.busy && helper.count("start") == starts, "busy blocks repeated actions")
        expect(NSApp.modalWindow == nil, "busy blocks nested dialogs")
        model.busy = false
        print("PASS: \(checks) app checks; disconnect, reconnect, key toggles, stale state, busy guards")
    }
}
