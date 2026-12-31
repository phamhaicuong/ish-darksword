import Foundation
import Combine
import JavaScriptCore

@MainActor
final class TerminalEngine: ObservableObject {
    @Published var outputLines: [String] = [
        "iSH-DarkSword Shell (iOS Userland + ClearSword)",
        "Type 'help' for commands (try: draw canxelo | pip canxelo | js 1+2)"
    ]
    @Published var dsStateText: String = "Idle"

    private let manager = DarkSwordManager.shared()
    private let jsContext = JSContext()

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
              draw <text>             Draw glowing text overlay in app (e.g. draw canxelo)
              pip <text>              Float text over iPhone Home Screen via PiP (e.g. pip canxelo)
              hide                    Hide overlay / stop PiP
              js <code>               Run JavaScript via JavaScriptCore (e.g. js 2+2)
              ds status               Show ClearSword/DarkSword status JSON
              ds activate             Run ClearSword (CVE-2025-43520)
              ds unsandbox            Clear sandbox label on current proc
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
            outputLines.append("[+] Overlay & PiP stopped.")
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
            outputLines.append("sh: \(bin): not found (no python/apk yet; use 'js', 'draw', 'pip', or 'ds')")
        }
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
            do {
                try manager.activate()
                outputLines.append("[+] DarkSword active: \(manager.lastLog)")
            } catch {
                outputLines.append("[-] Activate failed: \(error.localizedDescription)")
            }
        case "unsandbox":
            if manager.unsandboxCurrentProcess() {
                outputLines.append("[+] Unsandbox applied.")
            } else {
                outputLines.append("[-] Unsandbox failed (activate first).")
            }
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
