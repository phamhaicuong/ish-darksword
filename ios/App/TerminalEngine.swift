import Foundation
import Combine
import JavaScriptCore

@MainActor
final class TerminalEngine: ObservableObject {
    @Published var outputLines: [String] = [
        "iSH-DarkSword Shell (iOS Userland + ClearSword + PocketPy)",
        "Type 'help' for commands (try: py import hud; hud.text(120,300,'CANXELO',72); print(hud.present('kernel')))"
    ]
    @Published var dsStateText: String = "Idle"

    private let manager = DarkSwordManager.shared()
    private let jsContext = JSContext()

    init() {
        let overlay = KernelOverlayBridge.shared()
        overlay.homeScreenPresenter = { surface, mode in
            return FloatingCanvas.shared.presentIOSurface(surface, mode: mode)
        }
        overlay.homeScreenStopper = {
            FloatingCanvas.shared.stopAll()
        }
        FloatingCanvas.shared.onStatusLog = { [weak self] msg in
            self?.outputLines.append(msg)
        }
    }

    func refreshStatus() {
        switch manager.state {
        case .idle: dsStateText = "Idle"
        case .running: dsStateText = "Running..."
        case .active: dsStateText = "Active"
        case .unsupported: dsStateText = "Unsupported iOS"
        case .failed: dsStateText = "Failed"
        @unknown default: dsStateText = "Unknown"
        }
    }

    func execute(_ rawCommand: String) {
        let cmd = rawCommand.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cmd.isEmpty else { return }
        outputLines.append("localhost:~# \(cmd)")

        let parts = cmd.split(separator: " ", maxSplits: 1).map(String.init)
        let bin = parts[0]
        let rest = parts.count > 1 ? parts[1] : ""

        switch bin {
        case "help":
            outputLines.append("""
            Built-in commands:
              py <code>               Run Python (PocketPy) with built-in 'hud' module (no pip needed)
              python <file.py>        Run .py file in Documents or inline '-c "..."'
              draw <text>             Draw glowing text overlay in app (e.g. draw canxelo)
              pip <text>              Float text over iPhone Home Screen via PiP (e.g. pip canxelo)
              hide                    Hide overlay / stop PiP
              js <code>               Run JavaScript via JavaScriptCore (e.g. js 2+2)
              ds status               Show ClearSword/DarkSword status JSON
              ds activate             Run ClearSword (CVE-2025-43520)
              ds unsandbox            Clear sandbox label on current proc
              ds platformize          Copy launchd AMFI slot to current proc
              ds restore              Restore leaked KRW sockets cleanly
              ds ps [limit]           List kernel processes (pid, proc, name)
              ds procs                Locate SpringBoard/backboardd kernel proc & IOSurface ID
              ds kread <hex_addr>     Read 64-bit kernel address
              ds kwrite <hex> <val>   Write 64-bit kernel value
              uname                   Show iOS host info
              clear                   Clear terminal buffer
            """)
        case "clear":
            outputLines.removeAll()
        case "uname":
            let v = ProcessInfo.processInfo.operatingSystemVersion
            outputLines.append("Darwin iOS \(v.majorVersion).\(v.minorVersion).\(v.patchVersion) arm64")
        case "draw":
            let text = rest.isEmpty ? "CANXELO" : rest
            FloatingCanvas.shared.showInAppOverlay(text: text)
            outputLines.append("[+] Drew '\(text)' on screen.")
        case "pip":
            let text = rest.isEmpty ? "CANXELO" : rest
            let msg = FloatingCanvas.shared.startHomeScreenPiP(text: text)
            outputLines.append("[+] \(msg)")
        case "hide":
            FloatingCanvas.shared.stopAll()
            KernelOverlayBridge.shared().hideAll()
            outputLines.append("[+] Overlay & PiP stopped.")
        case "py", "python", "python3":
            runPythonCommand(rest)
        case "js":
            guard !rest.isEmpty else {
                outputLines.append("usage: js <expression>")
                return
            }
            if let val = jsContext?.evaluateScript(rest) {
                outputLines.append("\(val)")
            }
        case "ds":
            let args = rest.split(separator: " ").map(String.init)
            handleDarkSword(args)
        default:
            outputLines.append("sh: \(bin): not found (try 'py', 'js', 'draw', 'pip', or 'ds')")
        }
    }

    func runPythonScript(_ code: String) {
        let out = PythonBridge.runScript(code).trimmingCharacters(in: .newlines)
        if !out.isEmpty {
            outputLines.append(out)
        } else {
            outputLines.append("[py] done.")
        }
    }

    private func runPythonCommand(_ rest: String) {
        let trimmed = rest.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            outputLines.append("usage: py <code> | py -c \"<code>\" | py <file.py>")
            return
        }
        var code = trimmed
        if code.hasPrefix("-c ") {
            code = String(code.dropFirst(3)).trimmingCharacters(in: .whitespaces)
            if (code.hasPrefix("\"") && code.hasSuffix("\"")) || (code.hasPrefix("'") && code.hasSuffix("'")) {
                code = String(code.dropFirst().dropLast())
            }
        } else if code.hasSuffix(".py"), !code.contains("\n"), !code.contains(";") {
            let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first
            let fileURL = docs?.appendingPathComponent(code) ?? URL(fileURLWithPath: code)
            let out = PythonBridge.runFile(fileURL.path).trimmingCharacters(in: .newlines)
            outputLines.append(out.isEmpty ? "[py] done." : out)
            return
        }
        runPythonScript(code)
    }

    private func handleDarkSword(_ args: [String]) {
        guard let sub = args.first else {
            outputLines.append("usage: ds <status|activate|unsandbox|kread|kwrite>")
            return
        }
        switch sub {
        case "status":
            outputLines.append(manager.statusJSON().trimmingCharacters(in: .newlines))
        case "activate":
            if manager.state == .running {
                outputLines.append("[*] ClearSword is already running...")
                return
            }
            if manager.state == .active {
                outputLines.append("[+] DarkSword already active: \(manager.lastLog)")
                refreshStatus()
                return
            }
            dsStateText = "Running..."
            outputLines.append("[*] Running ClearSword on background thread...")
            DispatchQueue.global(qos: .userInitiated).async { [weak self] in
                guard let self else { return }
                var errMsg: String?
                do {
                    try self.manager.activate()
                } catch {
                    errMsg = error.localizedDescription
                }
                DispatchQueue.main.async {
                    if let errMsg {
                        self.outputLines.append("[-] Activate failed: \(errMsg)")
                    } else {
                        self.outputLines.append("[+] DarkSword active: \(self.manager.lastLog)")
                    }
                    self.refreshStatus()
                }
            }
            return
        case "unsandbox":
            if manager.unsandboxCurrentProcess() {
                outputLines.append("[+] Unsandbox applied.")
            } else {
                outputLines.append("[-] Unsandbox failed (activate first).")
            }
        case "platformize":
            if manager.platformizeCurrentProcess() {
                outputLines.append("[+] \(manager.lastLog)")
            } else {
                outputLines.append("[-] \(manager.lastLog)")
            }
        case "restore":
            manager.restoreKernelSockets()
            outputLines.append("[+] \(manager.lastLog)")
        case "ps":
            let limit = args.count >= 2 ? (UInt(args[1]) ?? 64) : 64
            let procs = manager.listKernelProcs(limit)
            if procs.isEmpty {
                outputLines.append("[-] No procs (activate first).")
            } else {
                for p in procs {
                    let pid = p["pid"] ?? 0
                    let addr = p["proc"] ?? "0x0"
                    let name = p["name"] ?? "?"
                    outputLines.append(String(format: "%5d  %-18@  %@", (pid as? Int) ?? 0, addr as? NSString ?? "", name as? NSString ?? ""))
                }
            }
        case "procs":
            outputLines.append("[*] \(KernelOverlayBridge.shared().infoString())")
        case "kread" where args.count >= 2:
            if let addr = UInt64(args[1].replacingOccurrences(of: "0x", with: ""), radix: 16) {
                var val: UInt64 = 0
                if manager.kread64(addr, valueOut: &val) {
                    outputLines.append(String(format: "0x%llx: 0x%016llx", addr, val))
                } else {
                    outputLines.append("[-] kread failed.")
                }
            } else {
                outputLines.append("[-] Invalid hex address.")
            }
        case "kwrite" where args.count >= 3:
            if let addr = UInt64(args[1].replacingOccurrences(of: "0x", with: ""), radix: 16),
               let val = UInt64(args[2].replacingOccurrences(of: "0x", with: ""), radix: 16) {
                if manager.kwrite64(addr, value: val) {
                    outputLines.append(String(format: "[+] Wrote 0x%016llx -> 0x%llx", val, addr))
                } else {
                    outputLines.append("[-] kwrite failed.")
                }
            } else {
                outputLines.append("[-] Invalid hex arguments.")
            }
        default:
            outputLines.append("Unknown ds subcommand: \(sub)")
        }
        refreshStatus()
    }
}
