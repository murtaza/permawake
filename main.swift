import AppKit
import IOKit.ps
import IOKit.pwr_mgt
import LocalAuthentication

final class AppDelegate: NSObject, NSApplicationDelegate {
    private let statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
    private let toggleItem = NSMenuItem(title: "Keep Awake (lid closed OK)", action: #selector(toggle), keyEquivalent: "")
    private let batteryItem = NSMenuItem(title: "", action: nil, keyEquivalent: "")
    private var assertionID: IOPMAssertionID = 0
    private var batteryTimer: Timer?
    private let batteryCutoff = 15

    private var active = false {
        didSet { refreshUI() }
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        toggleItem.target = self
        batteryItem.isEnabled = false

        let menu = NSMenu()
        menu.addItem(toggleItem)
        menu.addItem(.separator())
        menu.addItem(batteryItem)
        menu.addItem(.separator())
        let quit = NSMenuItem(title: "Quit PermaWake", action: #selector(quit), keyEquivalent: "q")
        quit.target = self
        menu.addItem(quit)
        statusItem.menu = menu

        active = Self.sleepCurrentlyDisabled()
        if active { holdIdleAssertion() }

        installTouchIDRuleOnFirstLaunch()

        batteryTimer = Timer.scheduledTimer(withTimeInterval: 60, repeats: true) { [weak self] _ in
            self?.checkBattery()
        }
        refreshUI()
    }

    func applicationWillTerminate(_ notification: Notification) {
        if active { _ = setSleepDisabled(false) }
    }

    @objc private func toggle() {
        if active {
            if setSleepDisabled(false) { releaseIdleAssertion(); active = false }
            return
        }
        guard Self.passwordlessPmsetAllowed() else {
            if setSleepDisabled(true) { holdIdleAssertion(); active = true }
            return
        }
        LAContext().evaluatePolicy(.deviceOwnerAuthentication, localizedReason: "turn on PermaWake") { ok, _ in
            DispatchQueue.main.async {
                guard ok, self.setSleepDisabled(true) else { return }
                self.holdIdleAssertion()
                self.active = true
            }
        }
    }

    @objc private func quit() {
        NSApp.terminate(nil)
    }

    private func refreshUI() {
        let symbol = active ? "cup.and.saucer.fill" : "cup.and.saucer"
        statusItem.button?.image = NSImage(systemSymbolName: symbol, accessibilityDescription: "PermaWake")
        toggleItem.state = active ? .on : .off
        if let (percent, onBattery) = Self.batteryStatus() {
            batteryItem.title = "Battery \(percent)%\(onBattery ? "" : " (charging)") · auto-off ≤ \(batteryCutoff)%"
        } else {
            batteryItem.title = "Battery: unknown"
        }
    }

    private func checkBattery() {
        refreshUI()
        guard active, let (percent, onBattery) = Self.batteryStatus(), onBattery, percent <= batteryCutoff else { return }
        if setSleepDisabled(false) {
            releaseIdleAssertion()
            active = false
        }
    }

    private func setSleepDisabled(_ disabled: Bool) -> Bool {
        let value = disabled ? "1" : "0"
        if Self.run("/usr/bin/sudo", ["-n", "/usr/bin/pmset", "-a", "disablesleep", value]) == 0 {
            return true
        }
        let script = "do shell script \"/usr/bin/pmset -a disablesleep \(value)\" with administrator privileges"
        var error: NSDictionary?
        NSAppleScript(source: script)?.executeAndReturnError(&error)
        return error == nil
    }

    private func holdIdleAssertion() {
        guard assertionID == 0 else { return }
        IOPMAssertionCreateWithName(
            kIOPMAssertionTypePreventUserIdleSystemSleep as CFString,
            IOPMAssertionLevel(kIOPMAssertionLevelOn),
            "PermaWake keeping system awake" as CFString,
            &assertionID
        )
    }

    private func releaseIdleAssertion() {
        guard assertionID != 0 else { return }
        IOPMAssertionRelease(assertionID)
        assertionID = 0
    }

    private func installTouchIDRuleOnFirstLaunch() {
        let key = "touchIDSetupAttempted"
        let defaults = UserDefaults.standard
        guard !defaults.bool(forKey: key), !Self.passwordlessPmsetAllowed() else { return }
        defaults.set(true, forKey: key)

        let user = NSUserName()
        guard user.range(of: "^[A-Za-z0-9._-]+$", options: .regularExpression) != nil else { return }
        let rule = "\(user) ALL=(root) NOPASSWD: /usr/bin/pmset -a disablesleep 0, /usr/bin/pmset -a disablesleep 1"
        let shell = "T=$(/usr/bin/mktemp) && /bin/echo '\(rule)' > $T && /usr/sbin/visudo -cf $T && /usr/bin/install -m 0440 -o root -g wheel $T /etc/sudoers.d/permawake; R=$?; /bin/rm -f $T; exit $R"
        let script = "do shell script \"\(shell)\" with prompt \"PermaWake needs your password once to set up Touch ID. After this, turning it on uses Touch ID.\" with administrator privileges"
        var error: NSDictionary?
        NSAppleScript(source: script)?.executeAndReturnError(&error)
    }

    private static func passwordlessPmsetAllowed() -> Bool {
        run("/usr/bin/sudo", ["-n", "-l", "/usr/bin/pmset", "-a", "disablesleep", "1"]) == 0
    }

    @discardableResult
    private static func run(_ path: String, _ args: [String]) -> Int32 {
        let task = Process()
        task.executableURL = URL(fileURLWithPath: path)
        task.arguments = args
        task.standardOutput = FileHandle.nullDevice
        task.standardError = FileHandle.nullDevice
        do { try task.run() } catch { return -1 }
        task.waitUntilExit()
        return task.terminationStatus
    }

    private static func sleepCurrentlyDisabled() -> Bool {
        let task = Process()
        task.executableURL = URL(fileURLWithPath: "/usr/bin/pmset")
        task.arguments = ["-g"]
        let pipe = Pipe()
        task.standardOutput = pipe
        try? task.run()
        task.waitUntilExit()
        let out = String(data: pipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
        return out.split(separator: "\n").contains { line in
            line.contains("SleepDisabled") && line.trimmingCharacters(in: .whitespaces).hasSuffix("1")
        }
    }

    private static func batteryStatus() -> (Int, Bool)? {
        guard let info = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
              let sources = IOPSCopyPowerSourcesList(info)?.takeRetainedValue() as? [CFTypeRef] else { return nil }
        for source in sources {
            guard let desc = IOPSGetPowerSourceDescription(info, source)?.takeUnretainedValue() as? [String: Any],
                  let current = desc[kIOPSCurrentCapacityKey] as? Int,
                  let max = desc[kIOPSMaxCapacityKey] as? Int, max > 0 else { continue }
            let onBattery = (desc[kIOPSPowerSourceStateKey] as? String) == kIOPSBatteryPowerValue
            return (current * 100 / max, onBattery)
        }
        return nil
    }
}

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.accessory)
app.run()
