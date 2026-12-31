import SwiftUI

/// Something that needs a PIN first: what to ask for, whose, and what to do once it's right.
struct PINRequest: Identifiable {
    enum Kind: Equatable { case enter, create, change, remove }

    let id = UUID()
    var kind: Kind
    /// Whose PIN will do; the first is shown.
    var profiles: [Profile]
    /// Why it's being asked.
    var reason: String? = nil
    var done: @MainActor () -> Void = {}
}

extension View {
    /// Presents the PIN screen for `request`, and carries on once it has closed.
    func pinGate(_ request: Binding<PINRequest?>) -> some View {
        modifier(PINGate(request: request))
    }
}

private struct PINGate: ViewModifier {
    @Binding var request: PINRequest?
    @State private var passed: (@MainActor () -> Void)?

    func body(content: Content) -> some View {
        content.fullScreenCover(item: $request, onDismiss: { passed?(); passed = nil }) { asked in
            PINEntryView(request: asked) { passed = asked.done }
        }
    }
}

/// PIN lock (design 14a): four dots and a keypad.
struct PINEntryView: View {
    let request: PINRequest
    var succeeded: () -> Void

    private enum Stage { case current, new, confirm }

    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var profile: Profile
    @State private var stage: Stage
    @State private var pin = ""
    @State private var current = ""
    @State private var first = ""
    @State private var message: String?
    @State private var working = false

    init(request: PINRequest, succeeded: @escaping () -> Void) {
        self.request = request
        self.succeeded = succeeded
        _profile = State(initialValue: request.profiles[0])
        _stage = State(initialValue: request.kind == .create ? .new : .current)
    }

    private var prompt: String {
        switch stage {
        case .current: request.kind == .enter ? "Enter your 4-digit PIN" : "Enter the current PIN"
        case .new: "Choose a 4-digit PIN"
        case .confirm: "Enter it again"
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Spacer()
                Button("Cancel") { dismiss() }.font(.zed(15, .semibold)).padding(20)
            }
            ProfileAvatar(profile: profile, size: 88).padding(.top, 20)
            Text(profile.name).font(.zed(22, .bold)).foregroundStyle(Palette.textPrimary).padding(.top, 18)
            if request.profiles.count > 1 {
                Menu("Use another adult's PIN") {
                    ForEach(request.profiles) { other in
                        Button(other.name) { profile = other; pin = ""; message = nil }
                    }
                }
                .font(.zed(13, .semibold)).padding(.top, 8)
            }
            if let reason = request.reason {
                Text(reason).font(.zed(13)).foregroundStyle(Palette.textSecondary)
                    .multilineTextAlignment(.center).padding(.horizontal, 30).padding(.top, 10)
            }
            Text(message ?? prompt)
                .font(.zed(14))
                .foregroundStyle(message == nil ? Palette.textSecondary : Palette.live)
                .multilineTextAlignment(.center)
                .frame(minHeight: 20)
                .padding(.horizontal, 30)
                .padding(.top, 6)
            HStack(spacing: 18) {
                ForEach(0..<4, id: \.self) { i in
                    Circle()
                        .fill(i < pin.count ? Palette.textPrimary : .clear)
                        .overlay(Circle().strokeBorder(i < pin.count ? Palette.textPrimary : Palette.textTertiary, lineWidth: 2))
                        .frame(width: 16, height: 16)
                }
            }
            .padding(.top, 22)
            .accessibilityElement()
            .accessibilityLabel("\(pin.count) of 4 digits entered")

            LazyVGrid(columns: Array(repeating: GridItem(.fixed(76), spacing: 26), count: 3), spacing: 20) {
                ForEach(["1", "2", "3", "4", "5", "6", "7", "8", "9", "clear", "0", "delete"], id: \.self) { key in
                    keyButton(key)
                }
            }
            .padding(.top, 30)
            .disabled(working)
            Spacer()
        }
        .frame(maxWidth: .infinity)
        .background {
            RadialGradient(colors: [Palette.heroTop, Palette.background], center: UnitPoint(x: 0.5, y: 0.12), startRadius: 20, endRadius: 600).ignoresSafeArea()
        }
        .onChange(of: pin) { _, value in
            guard value.count == 4 else { return }
            working = true
            Task {
                await submit(value)
                pin = ""
                working = false
            }
        }
    }

    private func submit(_ entered: String) async {
        message = nil
        switch stage {
        case .current:
            let result = await model.checkPIN(entered, for: profile)
            switch result {
            case .ok:
                current = entered
                if request.kind == .change { stage = .new }
                else if request.kind == .remove { await finish(model.removePIN(current: entered, for: profile)) }
                else { pass() }
            case .unset:
                // The switch was on, but no PIN was ever chosen.
                if request.kind == .remove { await finish(model.removePIN(current: "", for: profile)) }
                else {
                    stage = .new
                    message = "This profile has no PIN yet. Choose one."
                }
            default: show(result)
            }
        case .new:
            first = entered
            stage = .confirm
        case .confirm:
            guard entered == first else {
                stage = .new
                message = "Those didn't match. Choose a PIN again."
                return
            }
            if request.kind == .change { await finish(model.changePIN(entered, current: current, for: profile)) }
            else { await finish(model.createPIN(entered, for: profile)) }
        }
    }

    private func finish(_ result: PINResult) async {
        if result == .ok { pass() } else { show(result) }
    }

    private func pass() {
        succeeded()
        dismiss()
    }

    private func show(_ result: PINResult) {
        // Making one only to find there is one already (set on another device).
        let exists = stage != .current && request.kind == .create && result == .wrong
        stage = exists || request.kind != .create ? .current : (stage == .current ? .current : .new)
        message = switch result {
        case .wrong: exists ? "This profile already has a PIN. Enter it." : "Wrong PIN."
        case .locked: "Too many wrong PINs. Try again in a few minutes."
        case .unreachable: "Diffuse keeps this PIN and can't be reached."
        case .ok, .unset: nil
        }
    }

    @ViewBuilder private func keyButton(_ key: String) -> some View {
        Button {
            switch key {
            case "clear": pin = ""
            case "delete": if !pin.isEmpty { pin.removeLast() }
            default: if pin.count < 4 { pin.append(key) }
            }
        } label: {
            Group {
                switch key {
                case "clear": Text("Clear").font(.zed(14, .semibold))
                case "delete": Image(systemName: "delete.left").font(.system(size: 22))
                default: Text(key).font(.zed(30, .medium))
                }
            }
            .foregroundStyle(Int(key) == nil ? Palette.textSecondary : Palette.textPrimary)
            .frame(width: 76, height: 76)
            .background(Int(key) == nil ? Color.clear : Palette.surfaceStrong, in: Circle())
            .overlay(Circle().strokeBorder(Int(key) == nil ? .clear : Palette.stroke, lineWidth: 1))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(key == "delete" ? "Delete" : key)
    }
}
