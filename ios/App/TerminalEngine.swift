import Foundation
import Combine

@MainActor
final class TerminalEngine: ObservableObject {
    @Published var outputLines: [String] = [
        "iSH-DarkSword Shell (iOS Userland)",
        "Type 'help' for built-in & DarkSword commands."
    ]
    @Published var dsStateText: String = "Idle"

    private let manager = DarkSwordManager.shared()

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

        let parts = cmd.split(separator: " ").map(String.init)
        switch parts[0] {
        case "help":
            outputLines.append("""
            Built-in commands:
              ds status               Show DarkSword status JSON
              ds activate             Run DarkSword kexploit chain
              ds unsandbox            Clear sandbox label on current proc
              ds kread <hex_addr>     Read 64-bit kernel address
              ds kwrite <hex> <val>   Write 64-bit kernel value
              uname -a                Show iOS host info
              clear                   Clear terminal buffer
            """)
        case "clear":
            outputLines.removeAll()
        case "uname":
            let v = ProcessInfo.processInfo.operatingSystemVersion
            outputLines.append("Darwin iOS \(v.majorVersion).\(v.minorVersion).\(v.patchVersion) arm64")
        case "ds":
            handleDarkSword(Array(parts.dropFirst()))
        default:
            outputLines.append("sh: \(parts[0]): link libish.a for full x86 Alpine ELF execution")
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
