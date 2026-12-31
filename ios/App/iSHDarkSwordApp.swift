import SwiftUI

@main
struct iSHDarkSwordApp: App {
    var body: some Scene {
        WindowGroup {
            ContentView()
        }
    }
}

struct ContentView: View {
    @StateObject private var engine = TerminalEngine()
    @State private var inputText: String = ""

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
                Button("Activate") {
                    engine.execute("ds activate")
                }
                .buttonStyle(.borderedProminent)
                .tint(.green)
                .controlSize(.small)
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
    }
}
