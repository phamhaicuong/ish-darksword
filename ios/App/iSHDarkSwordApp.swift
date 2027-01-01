import SwiftUI

@main
struct iSHDarkSwordApp: App {
    var body: some Scene {
        WindowGroup {
            ContentView()
                .onReceive(NotificationCenter.default.publisher(for: UIApplication.willTerminateNotification)) { _ in
                    DarkSwordManager.shared().restoreKernelSockets()
                }
        }
    }
}

struct ContentView: View {
    @StateObject private var engine = TerminalEngine()
    @State private var inputText: String = ""
    @State private var showPythonEditor: Bool = false
    @State private var pythonSource: String = """
import hud

hud.init(0, 0)
hud.clear(0, 0, 0, 0)
hud.rect(80, 220, 1010, 240, 0, 255, 160, 220, False, 6)
hud.circle(585, 620, 90, 0, 255, 160, 180, False, 5)
hud.line(80, 480, 1090, 480, 4, 255, 220, 80, 255)
hud.text(140, 290, "CANXELO KERNEL HUD", 58, 0, 255, 160, 255)
print(hud.present("kernel"))
print(hud.info())
"""

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text("iSH-DarkSword")
                    .font(.headline)
                    .foregroundColor(.green)
                Spacer()
                Text(engine.dsStateText)
                    .font(.caption.monospaced())
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(Color.green.opacity(0.2))
                    .cornerRadius(6)
                Button("Py HUD") {
                    showPythonEditor = true
                }
                .buttonStyle(.bordered)
                .tint(.cyan)
                .controlSize(.small)
                Button("PiP") {
                    engine.execute("pip CANXELO HUD")
                }
                .buttonStyle(.bordered)
                .tint(.orange)
                .controlSize(.small)
                Button("Activate") {
                    engine.execute("ds activate")
                }
                .buttonStyle(.borderedProminent)
                .tint(.green)
                .controlSize(.small)
                .disabled(engine.dsStateText == "Running...")
            }
            .padding(10)
            .background(Color.black.opacity(0.92))

            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 4) {
                        ForEach(Array(engine.outputLines.enumerated()), id: \.offset) { idx, line in
                            Text(line)
                                .font(.system(size: 13, design: .monospaced))
                                .foregroundColor(.green)
                                .textSelection(.enabled)
                                .id(idx)
                        }
                    }
                    .padding(10)
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .background(Color.black)
                .onChange(of: engine.outputLines.count) { count in
                    if count > 0 {
                        proxy.scrollTo(count - 1, anchor: .bottom)
                    }
                }
            }

            HStack(spacing: 8) {
                Text("#")
                    .font(.system(size: 14, weight: .bold, design: .monospaced))
                    .foregroundColor(.green)
                TextField("Enter command (help, ds status, ds activate...)", text: $inputText)
                    .font(.system(size: 14, design: .monospaced))
                    .foregroundColor(.white)
                    .autocapitalization(.none)
                    .disableAutocorrection(true)
                    .onSubmit {
                        let cmd = inputText
                        inputText = ""
                        engine.execute(cmd)
                    }
                Button("Run") {
                    let cmd = inputText
                    inputText = ""
                    engine.execute(cmd)
                }
                .buttonStyle(.bordered)
                .tint(.green)
            }
            .padding(10)
            .background(Color(white: 0.12))
        }
        .preferredColorScheme(.dark)
        .sheet(isPresented: $showPythonEditor) {
            NavigationView {
                VStack(spacing: 12) {
                    TextEditor(text: $pythonSource)
                        .font(.system(size: 13, design: .monospaced))
                        .padding(8)
                        .background(Color(white: 0.1))
                        .cornerRadius(8)
                    HStack {
                        Button("Hide HUD") {
                            engine.execute("hide")
                            showPythonEditor = false
                        }
                        .buttonStyle(.bordered)
                        .tint(.red)
                        Spacer()
                        Button("Run Python") {
                            let src = pythonSource
                            showPythonEditor = false
                            DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) {
                                engine.runPythonScript(src)
                            }
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(.green)
                    }
                }
                .padding()
                .navigationTitle("PocketPy HUD Editor")
                .navigationBarTitleDisplayMode(.inline)
            }
            .preferredColorScheme(.dark)
        }
    }
}
