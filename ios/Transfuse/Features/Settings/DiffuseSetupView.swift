import SwiftUI

/// Asked once: what Diffuse is to this device.
struct DiffuseSetup: ViewModifier {
    @Environment(AppModel.self) private var model
    @State private var asking = false
    @State private var connecting = false

    func body(content: Content) -> some View {
        content
            .task { asking = model.chosenMode == nil }
            .alert("How is your Diffuse set up?", isPresented: $asking) {
                Button("It provides everything") { choose(.provider) }
                Button("I only use it to record") { choose(.dvr) }
                Button("I don't use Diffuse") { choose(.off) }
            } message: {
                Text("With everything, one Diffuse address brings your TV, films, music, books and podcasts, and your own addresses are used only when it can't be reached. You can change this in Settings.")
            }
            .sheet(isPresented: $connecting) { ServerConnectView() }
    }

    private func choose(_ mode: DiffuseMode) {
        model.chosenMode = mode.rawValue
        if mode != .off && model.server.baseURL == nil {
            connecting = true
        } else {
            Task { await model.resolveSources() }
        }
    }
}
