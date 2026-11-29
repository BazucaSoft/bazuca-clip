import AppKit
import Security
import ServiceManagement
import Carbon

var verbose = false
var signalSources: [DispatchSourceSignal] = []

let home = String(cString: getenv("HOME"))
let configDir = home + "/.config/clip"
let lockPath = configDir + "/lock"
let label = "com.bazucasoft.clip"  // bundle id, also the launchd label
let plistPath = home + "/Library/LaunchAgents/\(label).plist"  // macOS 12 and ad-hoc builds (see signedWithTeam)
let logPath = home + "/Library/Logs/clip.log"
let timeFormat: DateFormatter = { let f = DateFormatter(); f.dateFormat = "yyyy-MM-dd HH:mm:ss "; return f }()

/// Never logs clipboard contents.
func note(_ s: String) { fputs(timeFormat.string(from: Date()) + s + "\n", stderr) }

// MARK: - Paste

/// Puts the text back on the clipboard as plain text (formatting removed) and sends ⌘V to the app in front.
func paste(_ s: String) {
    let pb = NSPasteboard.general
    pb.clearContents()
    pb.setString(s, forType: .string)
    guard CGPreflightPostEventAccess() else { note("No Accessibility permission: copied but not pasted."); return }
    DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) {  // lets the app's window take the keyboard back
        let src = CGEventSource(stateID: .combinedSessionState)
        for down in [true, false] {
            let e = CGEvent(keyboardEventSource: src, virtualKey: CGKeyCode(kVK_ANSI_V), keyDown: down)
            e?.flags = .maskCommand
            e?.post(tap: .cghidEventTap)
        }
    }
}

// MARK: - Opening the history

/// ⌘⇧I and opening Bazuca Clip (Finder, Spotlight, Launchpad) while it runs: show the history, or hide it.
var toggleHistory: () -> Void = {}

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationShouldHandleReopen(_: NSApplication, hasVisibleWindows _: Bool) -> Bool {
        toggleHistory()
        return false
    }
}

private let appDelegate = AppDelegate()

// MARK: - Hotkey (⌘⇧I)

private var hotKeyRef: EventHotKeyRef?
private var onHotKey: () -> Void = {}

/// Carbon hot keys need no permission and cost nothing while waiting.
func registerHotKey(_ action: @escaping () -> Void) -> Bool {
    onHotKey = action
    var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
    InstallEventHandler(GetApplicationEventTarget(), { _, _, _ in
        DispatchQueue.main.async { onHotKey() }
        return noErr
    }, 1, &spec, nil, nil)
    let id = EventHotKeyID(signature: OSType(0x636C_6970), id: 1)  // "clip"
    return RegisterEventHotKey(UInt32(kVK_ANSI_I), UInt32(cmdKey | shiftKey), id, GetApplicationEventTarget(), 0, &hotKeyRef) == noErr
}

// MARK: - Commands

func runDaemon() {
    // launchd can't put "~" in the bundled plist's StandardErrorPath, so the log is opened here.
    if isatty(STDERR_FILENO) == 0 { freopen(logPath, "a", stderr); setvbuf(stderr, nil, _IOLBF, 0) }  // freopen makes it fully buffered
    try? FileManager.default.createDirectory(atPath: configDir, withIntermediateDirectories: true)
    let lock = open(lockPath, O_CREAT | O_RDWR, 0o644)
    guard lock >= 0, flock(lock, LOCK_EX | LOCK_NB) == 0 else { note("clip is already running."); exit(1) }

    let app = NSApplication.shared
    app.setActivationPolicy(.accessory)
    app.delegate = appDelegate

    let history = History()
    let popup = Popup()
    popup.onPick = { paste($0) }
    history.start()
    toggleHistory = { popup.isOpen ? popup.close() : popup.show(history.items) }
    guard registerHotKey(toggleHistory) else {
        note("Could not register ⌘⇧I (another app may be using it)."); exit(1)
    }

    let trusted = CGPreflightPostEventAccess()
    if !trusted {
        _ = AXIsProcessTrustedWithOptions(["AXTrustedCheckOptionPrompt": true] as CFDictionary)  // also lists the app in System Settings
        note("Missing Accessibility permission (needed to paste): System Settings → Privacy & Security → Accessibility.")
    }
    // The permission answer is cached for the life of the process: when it was missing, start again
    // (launchd restarts on a non-zero exit) once the Accessibility list changes. The history is still empty then.
    DistributedNotificationCenter.default().addObserver(forName: NSNotification.Name("com.apple.accessibility.api"),
                                                        object: nil, queue: .main) { _ in
        guard !trusted else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { note("Accessibility settings changed: restarting."); exit(1) }
    }

    for sig in [SIGTERM, SIGINT] {
        signal(sig, SIG_IGN)
        let src = DispatchSource.makeSignalSource(signal: sig, queue: .main)
        src.setEventHandler { exit(0) }
        src.resume()
        signalSources.append(src)
    }
    note("Running: ⌘⇧I shows the clipboard history.")
    app.run()
}

@discardableResult
func run(_ path: String, _ args: [String]) -> Int32 {
    let p = Process()
    p.executableURL = URL(fileURLWithPath: path)
    p.arguments = args
    p.standardOutput = FileHandle.nullDevice
    p.standardError = FileHandle.nullDevice
    guard (try? p.run()) != nil else { return -1 }
    p.waitUntilExit()
    return p.terminationStatus
}

func install() {
    guard let exe = Bundle.main.executableURL?.resolvingSymlinksInPath().path else { return }
    if #available(macOS 13, *), signedWithTeam() {
        // Registered from inside the app, Login Items shows it with the app's name and icon.
        // Unregister first so a rebuilt app is the one that runs.
        legacyUninstall()
        let service = SMAppService.agent(plistName: "\(label).plist")
        try? service.unregister()
        do { try service.register() } catch { note("Could not register \(label): \(error)"); exit(1) }
        if service.status == .requiresApproval {
            print("Turn on Bazuca Clip in System Settings > General > Login Items.")
            SMAppService.openSystemSettingsLoginItems()
        }
    } else {
        unregisterAgent()
        legacyInstall(exe)
    }
    print("""
        Installed: clip starts now and at every login.
        The first time, macOS asks for Accessibility permission for \(exe) (to paste).
        Log: ~/Library/Logs/clip.log
        """)
}

func legacyInstall(_ exe: String) {
    let plist = """
        <?xml version="1.0" encoding="UTF-8"?>
        <!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
        <plist version="1.0">
        <dict>
            <key>Label</key><string>\(label)</string>
            <key>ProgramArguments</key><array><string>\(exe)</string><string>run</string></array>
            <key>RunAtLoad</key><true/>
            <key>KeepAlive</key><dict><key>SuccessfulExit</key><false/></dict>
            <key>ProcessType</key><string>Interactive</string>
            <key>StandardErrorPath</key><string>\(logPath)</string>
        </dict>
        </plist>

        """
    do { try plist.write(toFile: plistPath, atomically: true, encoding: .utf8) } catch {
        note("Could not write \(plistPath): \(error)"); exit(1)
    }
    run("/bin/launchctl", ["bootout", "gui/\(getuid())/\(label)"])
    usleep(500_000)  // bootstrap fails while the old instance is still being removed
    guard run("/bin/launchctl", ["bootstrap", "gui/\(getuid())", plistPath]) == 0 else {
        note("launchctl failed to load \(plistPath)."); exit(1)
    }
}

func legacyUninstall() {
    guard FileManager.default.fileExists(atPath: plistPath) else { return }
    run("/bin/launchctl", ["bootout", "gui/\(getuid())/\(label)"])
    try? FileManager.default.removeItem(atPath: plistPath)
}

/// SMAppService pins the login item to the app's signature: an ad-hoc signed build (no team) is refused after every
/// rebuild or update (OS_REASON_CODESIGNING), so those builds use a LaunchAgent in ~/Library/LaunchAgents instead.
func signedWithTeam() -> Bool {
    var code: SecStaticCode?
    var info: CFDictionary?
    guard SecStaticCodeCreateWithPath(Bundle.main.bundleURL as CFURL, [], &code) == errSecSuccess, let code,
          SecCodeCopySigningInformation(code, SecCSFlags(rawValue: kSecCSSigningInformation), &info) == errSecSuccess
    else { return false }
    return (info as? [String: Any])?[kSecCodeInfoTeamIdentifier as String] != nil
}

func unregisterAgent() {
    if #available(macOS 13, *) { try? SMAppService.agent(plistName: "\(label).plist").unregister() }
}

func uninstall() {
    unregisterAgent()
    legacyUninstall()
    print("Removed start at login.")
}

func help() {
    print("""
        clip — clipboard history at the mouse cursor (⌘⇧I)

        Commands:
          clip install      start automatically at login (launchd)
          clip uninstall    remove start at login
          clip run [-v]     run in the foreground (-v prints events, never contents)
          clip help         show this list

        In the list: ↑↓ or the mouse to choose, Return or click to paste, Esc to close.
        The history is kept in memory only (last \(History.limit) copies) and is gone when clip quits.
        """)
}

// MARK: - main

setvbuf(stdout, nil, _IOLBF, 0)
var args = CommandLine.arguments.dropFirst().filter { !$0.hasPrefix("-psn") }
// Opened from Finder, Spotlight or Launchpad while not running (no arguments, no terminal): run.
if args.isEmpty && isatty(STDIN_FILENO) == 0 { args = ["run"] }

switch args.first {
case "run":
    verbose = args.contains("-v")
    runDaemon()
case "install": install()
case "uninstall": uninstall()
case nil, "help", "-h", "--help": help()
default:
    note("Unknown command: \(args[0])\n")
    help()
    exit(1)
}
