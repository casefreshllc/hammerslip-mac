import HammerSlipCore
import SwiftUI

/// The "Whatnot API…" window: connect HammerSlip to the seller's Whatnot account with a
/// personal access token.
struct WhatnotConnectView: View {
    @EnvironmentObject var m: AppModel
    @Environment(\.dismiss) private var dismiss

    @State private var token = ""
    @State private var showToken = false
    @State private var liveOnly = true
    @State private var result = ""
    @State private var level: ConnLevel?
    @State private var testing = false

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Connect your Whatnot account").font(.title2).bold()
            Text("HammerSlip checks your Whatnot orders about once a second and prints a label as soon as "
                 + "each payment goes through. Create a personal access token in Whatnot's developer dashboard "
                 + "with read access to orders, shows and customers, and paste it here.")
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            Link("How to create a token", destination: URL(string: WhatnotClient.tokenHelpURL)!)
                .padding(.bottom, 6)
            Text("Personal access token")
            HStack {
                Group {
                    if showToken {
                        TextField("", text: $token)
                    } else {
                        SecureField("", text: $token)
                    }
                }
                .textFieldStyle(.roundedBorder)
                Toggle("Show", isOn: $showToken).toggleStyle(.checkbox)
            }
            Toggle("Only print sales from my live show", isOn: $liveOnly).toggleStyle(.checkbox)
            Text("Your token is kept in your Mac's Keychain.")
                .font(.callout)
                .foregroundStyle(.secondary)
            if !result.isEmpty {
                Text(result)
                    .foregroundColor(level.map { Theme.level($0, dark: m.cfg.darkMode) } ?? .secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 6)
            }
            HStack {
                Button(testing ? "Testing…" : "Test connection", action: test).disabled(testing)
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Save", action: save).keyboardShortcut(.defaultAction)
            }
            .padding(.top, 10)
        }
        .padding(24)
        .frame(width: 540)
        .onAppear {
            let s = WhatnotSettings.load()
            token = s.token
            liveOnly = s.liveOnly
        }
    }

    private func say(_ text: String, _ l: ConnLevel?) {
        result = text
        level = l
    }

    private func test() {
        let tok = token.trimmingCharacters(in: .whitespacesAndNewlines)
        if tok.isEmpty {
            say("Paste your token first.", .bad)
            return
        }
        testing = true
        say("Checking with Whatnot…", nil)
        Task {
            var text: String, lvl: ConnLevel
            do {
                let (user, warn) = try await WhatnotClient.testToken(tok)
                text = "Connected as @\(user). " + (warn ?? "Everything HammerSlip needs is allowed.")
                lvl = warn == nil ? .ok : .warn
            } catch {
                text = error.localizedDescription
                lvl = .bad
            }
            let (t, l) = (text, lvl)
            await MainActor.run {
                testing = false
                say(t, l)
            }
        }
    }

    private func save() {
        let tok = token.trimmingCharacters(in: .whitespacesAndNewlines)
        if tok.isEmpty {
            say("Paste your token first.", .bad)
            return
        }
        WhatnotSettings(token: tok, liveOnly: liveOnly).save()
        dismiss()
        m.apiRestart()
    }
}
