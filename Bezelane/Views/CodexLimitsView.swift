import SwiftUI
import AppKit

struct CodexLimitsView: View {
    @ObservedObject var model: AppModel
    @State private var copiedID: UUID?

    var body: some View {
        Group {
            if model.isAddingAccount {
                addPanel
            } else if let account = model.selected {
                detail(account)
            }
        }
        .onChange(of: model.expanded) { _, _ in copiedID = nil }
    }

    private func avatar(_ account: Account, size: CGFloat) -> some View {
        let url = model.stats[account.id]?.profile?.picture
        return AsyncImage(url: url?.scheme == "https" ? url : nil) { image in
            image.resizable().scaledToFill()
        } placeholder: {
            // A stable, symmetric pixel portrait for accounts without a photo.
            let seed = (account.email ?? account.id.uuidString).utf8.reduce(UInt32(5381)) { $0 &* 33 &+ UInt32($1) }
            let color = Color(hue: 0.50 + Double(seed % 160) / 1000, saturation: 0.52, brightness: 1)
            Canvas { context, bounds in
                let unit = bounds.width / 9
                for row in 0..<5 {
                    for col in 0..<5 {
                        let bit = row * 3 + min(col, 4 - col)
                        guard seed & (1 << bit) != 0 || (row == 2 && col == 2) else { continue }
                        let rect = CGRect(x: CGFloat(col + 2) * unit, y: CGFloat(row + 2) * unit,
                                          width: unit, height: unit)
                        context.fill(Path(ellipseIn: rect), with: .color(color))
                    }
                }
            }
            .background(color.opacity(0.18)).background(Night.slate)
        }
        .id(account.id)
        .frame(width: size, height: size)
        .clipShape(Circle())
        .accessibilityHidden(true)
    }

    private var accountSwitcher: some View {
        let buttons = HStack(spacing: 8) {
            ForEach(model.accounts) { account in
                let active = account.id == model.selected?.id
                Button { model.select(account) } label: {
                    avatar(account, size: 26)
                        .padding(3)
                        .background(Night.black, in: Circle())
                        .overlay(Circle().strokeBorder(active ? Night.sky : .clear, lineWidth: 1.5))
                }
                .buttonStyle(.plain)
                .accessibilityLabel(account.email ?? account.shortName)
                .accessibilityAddTraits(active ? .isSelected : [])
                .help([account.email, account.workspace, account.plan?.capitalized].compactMap { $0 }.joined(separator: " · "))
            }
        }
        return ViewThatFits(in: .horizontal) {
            buttons.fixedSize()
            ScrollView(.horizontal, showsIndicators: false) { buttons }
        }
        .frame(height: 32)
    }

    private func detail(_ account: Account) -> some View {
        let stats = model.stats[account.id]
        return VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                avatar(account, size: 36)
                VStack(alignment: .leading, spacing: 2) {
                    Text(stats?.profile?.name ?? account.shortName)
                        .font(.system(size: 16, weight: .semibold)).tracking(-0.5)
                    if let email = account.email {
                        Text(email).font(.system(size: 11)).foregroundStyle(.white.opacity(0.75))
                            .truncationMode(.middle).help(email)
                    }
                }
                .lineLimit(1)
                Spacer(minLength: 0)
                if let plan = account.plan, !plan.isEmpty {
                    Text("ChatGPT \(plan.capitalized)")
                        .font(.system(size: 10, weight: .medium, design: .monospaced))
                        .foregroundStyle(Night.ice)
                        .padding(.horizontal, 10).padding(.vertical, 5)
                        .background(Night.black.opacity(0.72), in: Capsule())
                        .overlay(Capsule().strokeBorder(Night.ice.opacity(0.5), lineWidth: 0.7))
                        .fixedSize()
                        .help(account.workspace ?? plan)
                }
            }
            if let windows = stats?.rate?.windows, !windows.isEmpty {
                HStack(spacing: 12) {
                    ForEach(windows.indices, id: \.self) { limitRing(windows[$0]) }
                }
                .padding(.vertical, model.accounts.count > 1 ? 3 : 14)
            } else {
                Text(model.codexMissing ? "Codex not found. Install Codex, then refresh." : (stats == nil ? "Loading limits…" : "No limits available"))
                    .font(.system(size: 12))
                    .foregroundStyle(.white.opacity(0.75))
                    .frame(height: 60)
            }
            if model.accounts.count > 1 { accountSwitcher }
            footer(account, stats)
                .frame(maxHeight: .infinity, alignment: .bottom)
        }
    }

    private func limitRing(_ window: RateWindow) -> some View {
        let diameter: CGFloat = model.accounts.count > 1 ? 54 : 70
        return HStack(spacing: 10) {
            ZStack {
                LimitRing(remaining: window.remaining, diameter: diameter, lineWidth: 5)
                VStack(spacing: 0) {
                    Text("\(window.remaining)%")
                        .font(.system(size: diameter > 54 ? 16 : 12, weight: .semibold, design: .rounded).monospacedDigit())
                    Text("left").font(.system(size: 10)).foregroundStyle(.white.opacity(0.7))
                }
                .allowsHitTesting(false)
            }
            VStack(alignment: .leading, spacing: 3) {
                Text(window.windowDurationMins == nil ? "Limit" : "\(Format.window(window.windowDurationMins)) limit")
                    .font(.system(size: 12, weight: .semibold))
                Text(Format.reset(window.resetsAt))
                    .font(.system(size: 11)).foregroundStyle(.white.opacity(0.75))
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }

    private func footer(_ account: Account, _ stats: AccountStats?) -> some View {
        HStack(spacing: 10) {
            if let error = stats?.error {
                Text(error).foregroundStyle(.orange).lineLimit(1).help(error)
            } else if let updated = stats?.updated {
                Text("Updated \(updated, style: .time)")
                    .font(.system(size: 10, design: .monospaced))
                    .foregroundStyle(.white.opacity(0.75))
                    .lineLimit(1)
            }
            Spacer()
            if model.confirmingRemove {
                Button("Cancel") { model.confirmingRemove = false }
                Button("Confirm removal") { model.removeSelected() }.foregroundStyle(.red)
            } else {
                Button {
                    model.copy(model.terminalCommand(for: account))
                    copiedID = account.id
                } label: {
                    Label(copiedID == account.id ? "Copied" : "Copy command",
                          systemImage: copiedID == account.id ? "checkmark" : "doc.on.doc")
                }
                .task(id: copiedID) {
                    guard copiedID != nil else { return }
                    try? await Task.sleep(for: .seconds(2))
                    if !Task.isCancelled { copiedID = nil }
                }
                .foregroundStyle(Night.ice)
                .help("Run Codex in Terminal as this account")
                IconButton("trash", "Remove account") { model.confirmingRemove = true }
                    .foregroundStyle(.white.opacity(0.75))
            }
        }
        .buttonStyle(.plain)
        .font(.system(size: 11, weight: .medium))
    }

    private var addPanel: some View {
        VStack(spacing: 7) {
            Spacer(minLength: 0)
            if model.codexMissing {
                Text("Codex was not found on this Mac.").font(.system(size: 13, weight: .semibold))
                Text("In Terminal run  npm i -g @openai/codex  and then try again.")
                    .font(.system(size: 11))
                    .textSelection(.enabled)
            }
            if let login = model.login {
                Text(login.message).font(.system(size: 13, weight: .semibold))
                if let code = login.code {
                    Text(code).font(.system(size: 28, weight: .bold, design: .monospaced))
                    Text("Code copied").font(.system(size: 10)).foregroundStyle(.white.opacity(0.75))
                } else {
                    ProgressView().controlSize(.small)
                }
                HStack {
                    if let url = login.url {
                        Button("Open page") { NSWorkspace.shared.open(url) }
                        Button("Copy link") { model.copy(url.absoluteString) }
                    }
                    Button("Cancel") { model.cancelLogin() }
                }
                Text("Wrong account in the browser? Copy the link into a private window.")
                    .font(.system(size: 10))
                    .foregroundStyle(.white.opacity(0.75))
            } else {
                Text("Add a ChatGPT account").font(.system(size: 13, weight: .semibold))
                Button("Sign in with browser") { model.startLogin(deviceCode: false) }
                    .buttonStyle(.borderedProminent).tint(Night.blue)
                Button("Sign in with a device code") { model.startLogin(deviceCode: true) }
                    .help("May need device code login turned on in ChatGPT security settings")
                if !model.hasSystemAccount {
                    Button("Use this Mac's current Codex login") { model.addSystemAccount() }
                }
            }
            if let error = model.loginError {
                Text(error).font(.system(size: 10)).foregroundStyle(.orange).lineLimit(2)
            }
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity)
    }
}
