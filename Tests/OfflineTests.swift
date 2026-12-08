import Foundation
import Darwin

// Opt-in integration test. It briefly changes the real power setting, then
// restores it. Never take over an existing session or a session started by a user.
@main
enum OfflineTests {
    static var checks = 0
    static func check(_ value: Bool, _ label: String) throws {
        checks += 1
        guard value else { throw CapsError.message("FAIL: " + label) }
    }
    static func powerSetting() throws -> String {
        let process = Process()
        let pipe = Pipe()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/pmset")
        process.arguments = ["-g"]
        process.standardOutput = pipe
        try process.run()
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        let text = String(decoding: data, as: UTF8.self)
        guard let line = text.split(separator: "\n").first(where: { $0.contains("SleepDisabled") }) else {
            throw CapsError.message("Cannot read SleepDisabled")
        }
        return String(line).trimmingCharacters(in: .whitespacesAndNewlines)
    }
    static func run() throws {
        let internet = socket(AF_INET, SOCK_STREAM, 0)
        guard internet >= 0 else { throw CapsError.message("Cannot create network test socket") }
        defer { close(internet) }
        setSocketTimeout(internet)
        var address = sockaddr_in()
        address.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        address.sin_family = sa_family_t(AF_INET)
        address.sin_port = UInt16(9).bigEndian
        // Reserved documentation address; sandbox must reject before any traffic.
        _ = inet_pton(AF_INET, "192.0.2.1", &address.sin_addr)
        let connected = withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                connect(internet, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }
        let networkError = errno
        try check(connected == -1 && networkError == EPERM, "external IP access is denied")
        print("External IP connections blocked; testing local helper")

        let initial = try helperCall(HelperRequest(action: "status"))
        try check(initial.ok && !initial.active, "no existing session may be interrupted")
        let originalPower = try powerSetting()
        let token = UUID().uuidString
        defer {
            if let status = try? helperCall(HelperRequest(action: "status")), status.ownerToken == token {
                _ = try? helperCall(HelperRequest(action: "stop"))
            }
        }
        let started = try helperCall(HelperRequest(action: "start", seconds: 1800, token: token))
        try check(started.ok && started.active && started.ownerToken == token, "start without internet")
        var latest = started
        for _ in 0..<6 {
            Thread.sleep(forTimeInterval: 4)
            latest = try helperCall(HelperRequest(action: "heartbeat", token: token))
            try check(latest.ok && latest.active && latest.ownerToken == token, "offline heartbeat keeps session alive")
        }
        try check(latest.remaining < started.remaining && latest.remaining > 1700, "offline timer counts down")
        print("Timer stayed active for 24 seconds, beyond the 20-second watchdog")
        let stopped = try helperCall(HelperRequest(action: "stop"))
        try check(stopped.ok && !stopped.active, "stop without internet")
        try check(try powerSetting() == originalPower, "original power setting restored")
        print("PASS: \(checks) offline integration checks; start, countdown, heartbeat, stop, power restoration")
    }
    static func main() {
        do { try run() }
        catch {
            fputs(error.localizedDescription + "\n", stderr)
            exit(1)
        }
    }
}
