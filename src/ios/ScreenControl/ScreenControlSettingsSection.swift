import SwiftUI

/// Settings › Agent Tools › Control this iPad. Off until the owner turns it on.
struct ScreenControlSettingsSection: View {
    @AppStorage(AgentToolSwitch.screenControl.key) private var enabled = AgentToolSwitch.screenControl.defaultValue
    @State private var isSetUp = ControlKey.isSetUp
    @State private var confirmsRemoval = false

    var body: some View {
        Section {
            Toggle(isOn: $enabled) {
                HStack(spacing: ToolsSettingsView.toolIconSpacing) {
                    Image(systemName: "hand.tap")
                        .foregroundStyle(enabled ? Color.accentColor : .secondary)
                        .frame(width: ToolsSettingsView.toolIconColumn)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Control this iPad")
                        Text(isSetUp ? "Ready" : "Needs a one-time setup").font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
            .disabled(!isSetUp)
            #if !targetEnvironment(simulator)
            // A page inside Settings, not a sheet: a second sheet closes Settings.
            NavigationLink(isSetUp ? "Make a new control key" : "Set up on this iPad") { ControlPairingPage() }
            #endif
            if isSetUp {
                Button("Remove the control key", role: .destructive) { confirmsRemoval = true }
            }
        } footer: {
            Text("Lets OpenPad check the battery's health, open other apps, read the screen, tap and type. It asks you before each task, and again when it sees a button like Send, Submit or Pay. It cannot recognize every button, so stay nearby. To stop it, open OpenPad. Pictures of the screen go to your AI provider.")
        }
        .onAppear { isSetUp = ControlKey.isSetUp }
        .confirmationDialog("Remove the control key?", isPresented: $confirmsRemoval, titleVisibility: .visible) {
            Button("Remove", role: .destructive) {
                ControlKey.remove()
                (enabled, isSetUp) = (false, false)
            }
        } message: {
            Text("OpenPad will not be able to control this iPad until you set it up again.")
        }
    }
}

#if !targetEnvironment(simulator)
/// The owner pairs OpenPad with this iPad: a code here, typed in the Settings app.
private struct ControlPairingPage: View {
    @ObservedObject private var pairing = ControlPairing.shared
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        ScrollView {
            VStack(spacing: 20) {
                switch pairing.step {
                case .idle:
                    Text("OpenPad makes a key that lets it see and touch this iPad's screen. You confirm it once in the Settings app with a code.")
                    Text("Before you start: Developer Mode must be on, and Wi-Fi must be on.").font(.callout).foregroundStyle(.secondary)
                    Button("Start") { pairing.start() }.buttonStyle(.borderedProminent)
                case .waiting(let code):
                    Text("Your code").font(.headline)
                    Text(code).font(.system(size: 54, weight: .semibold, design: .monospaced)).textSelection(.enabled)
                    VStack(alignment: .leading, spacing: 8) {
                        Text("1. Remember the code.")
                        Text("2. Open the Settings app, then Privacy & Security, then Developer Mode.")
                        Text("3. Under Other Devices, tap Pair with OpenPad, then Pair, and type the code.")
                        Text("4. Come back here.")
                    }
                    Text("Do not share the code. Pairing stops by itself after five minutes.").font(.callout).foregroundStyle(.secondary)
                case .checking:
                    ProgressView()
                    Text("Trying the new key…")
                case .done:
                    Image(systemName: "checkmark.circle.fill").font(.system(size: 48)).foregroundStyle(.green)
                    Text("Ready. OpenPad can control this iPad when you allow a task.")
                    Button("Done") { dismiss() }.buttonStyle(.borderedProminent)
                case .failed(let why):
                    Image(systemName: "exclamationmark.triangle.fill").font(.system(size: 40)).foregroundStyle(.orange)
                    Text(why)
                    Button("Try again") { pairing.start() }.buttonStyle(.borderedProminent)
                }
            }
            .multilineTextAlignment(.center)
            .frame(maxWidth: .infinity)
            .padding(24)
        }
        .navigationTitle("Set up control")
        .navigationBarTitleDisplayMode(.inline)
        .onDisappear { ControlPairing.shared.cancel() }
    }
}
#endif
