import SwiftUI
import AppKit

struct AntigravityLimitsView: View {
    @ObservedObject var model: AppModel
    @State private var copiedID: UUID?

    var body: some View {
        Group {
            if model.isAddingAgyAccount {
                addPanel
            } else if let account = model.selectedAgy {
                detail(account)
            }
        }
        .onChange(of: model.expanded) { _, _ in copiedID = nil }
    }

    private func stats(for account: AgyAccount) -> AntigravityStats {
        model.agyStats[account.id] ?? AntigravityStats()
    }

    private func activeGroup(for account: AgyAccount) -> AntigravityGroup? {
        let current = stats(for: account)
        if let name = model.selectedAntigravityGroups[account.id],
           let hit = current.groups.first(where: { $0.name == name }) {
            return hit
        }
        return current.groups.first
    }

    private func avatar(_ account: AgyAccount, size: CGFloat) -> some View {
        PixelAvatar(seedKey: account.email ?? account.id.uuidString, imageURL: nil, size: size)
    }

    private var accountSwitcher: some View {
        let buttons = HStack(spacing: 8) {
            ForEach(model.agyAccounts) { account in
                let active = account.id == model.selectedAgy?.id
                Button { model.selectAgy(account) } label: {
                    avatar(account, size: 24)
                        .padding(3)
                        .background(Night.black, in: Circle())
                        .overlay(Circle().strokeBorder(active ? Night.sky : .clear, lineWidth: 1.5))
                }
                .buttonStyle(.plain)
                .accessibilityLabel(account.email ?? account.shortName)
                .accessibilityAddTraits(active ? .isSelected : [])
                .help([account.email, account.authMethod].compactMap { $0 }.joined(separator: " · "))
            }
        }
        return ViewThatFits(in: .horizontal) {
            buttons.fixedSize()
            ScrollView(.horizontal, showsIndicators: false) { buttons }
        }
        .frame(height: 30)
    }

    private func detail(_ account: AgyAccount) -> some View {
        let current = stats(for: account)
        let active = activeGroup(for: account)
        let hasMultiGroups = current.groups.count > 1
        let hasMultiAccounts = model.agyAccounts.count > 1
        let tightLayout = hasMultiGroups && hasMultiAccounts
        return VStack(alignment: .leading, spacing: tightLayout ? 8 : 10) {
            header(account, current, active)
            if let group = active, !group.buckets.isEmpty {
                HStack(spacing: 12) {
                    ForEach(group.buckets) { bucket in
                        LimitWindowRow(
                            remaining: bucket.remaining,
                            title: bucket.windowTitle,
                            resetText: Format.reset(bucket.resetsAt),
                            diameter: tightLayout ? 52 : (hasMultiGroups || hasMultiAccounts ? 54 : 70)
                        )
                    }
                }
                .padding(.vertical, tightLayout ? 0 : (hasMultiGroups || hasMultiAccounts ? 3 : 14))
            } else {
                Text(emptyMessage(current))
                    .font(.system(size: 12))
                    .foregroundStyle(.white.opacity(0.75))
                    .frame(height: 60)
            }
            if hasMultiGroups { groupSwitcher(for: account, current: current, active: active, compact: tightLayout) }
            if hasMultiAccounts { accountSwitcher }
            footer(account, current)
                .frame(maxHeight: .infinity, alignment: .bottom)
        }
    }

    private func emptyMessage(_ current: AntigravityStats) -> String {
        if model.agyMissing {
            return "Antigravity CLI (agy) not found. Install agy, then refresh."
        }
        if let error = current.error {
            return error
        }
        return model.refreshingAntigravity ? "Loading Antigravity limits…" : "No limits available"
    }

    private func header(_ account: AgyAccount, _ current: AntigravityStats, _ active: AntigravityGroup?) -> some View {
        let displayEmail = account.email ?? current.account?.email
        let badge = active?.name ?? account.authMethod ?? current.account?.authMethod
        return HStack(spacing: 10) {
            avatar(account, size: 36)
            VStack(alignment: .leading, spacing: 2) {
                Text(current.account?.shortName ?? account.shortName)
                    .font(.system(size: 16, weight: .semibold)).tracking(-0.5)
                if let displayEmail {
                    Text(displayEmail).font(.system(size: 11)).foregroundStyle(.white.opacity(0.75))
                        .truncationMode(.middle).help(displayEmail)
                }
            }
            .lineLimit(1)
            Spacer(minLength: 0)
            if let badge, !badge.isEmpty {
                Text(badge)
                    .font(.system(size: 10, weight: .medium, design: .monospaced))
                    .foregroundStyle(Night.ice)
                    .padding(.horizontal, 10).padding(.vertical, 5)
                    .background(Night.black.opacity(0.72), in: Capsule())
                    .overlay(Capsule().strokeBorder(Night.ice.opacity(0.5), lineWidth: 0.7))
                    .fixedSize()
                    .help(active?.description ?? account.authMethod ?? "")
            }
        }
    }

    private func groupSwitcher(for account: AgyAccount, current: AntigravityStats,
                               active: AntigravityGroup?, compact: Bool) -> some View {
        let buttons = HStack(spacing: 6) {
            ForEach(current.groups) { group in
                let isSelected = group.name == active?.name
                Button { model.selectedAntigravityGroups[account.id] = group.name } label: {
                    Text(group.name)
                        .font(.system(size: 10, weight: .medium))
                        .padding(.horizontal, 10).padding(.vertical, compact ? 4 : 5)
                        .background(isSelected ? Night.sky.opacity(0.24) : Night.black.opacity(0.72), in: Capsule())
                        .overlay(Capsule().strokeBorder(isSelected ? Night.sky : Night.ice.opacity(0.25), lineWidth: 1))
                }
                .buttonStyle(.plain)
                .help(group.description)
            }
        }
        return ViewThatFits(in: .horizontal) {
            buttons.fixedSize()
            ScrollView(.horizontal, showsIndicators: false) { buttons }
        }
        .frame(height: compact ? 26 : 32)
    }

    private func footer(_ account: AgyAccount, _ current: AntigravityStats) -> some View {
        HStack(spacing: 10) {
            if let error = current.error {
                Text(error).foregroundStyle(.orange).lineLimit(1).help(error)
            } else if let updated = current.updated {
                Text("Updated \(updated, style: .time)")
                    .font(.system(size: 10, design: .monospaced))
                    .foregroundStyle(.white.opacity(0.75))
                    .lineLimit(1)
            }
            Spacer()
            if model.confirmingRemoveAgy {
                Button("Cancel") { model.confirmingRemoveAgy = false }
                Button("Confirm removal") { model.removeSelectedAgy() }.foregroundStyle(.red)
            } else {
                let command = model.agyTerminalCommand(for: account)
                Button {
                    guard let command else { return }
                    model.copy(command)
                    copiedID = account.id
                } label: {
                    Label(copiedID == account.id ? "Copied" : "Copy command",
                          systemImage: copiedID == account.id ? "checkmark" : "doc.on.doc")
                }
                .disabled(command == nil)
                .task(id: copiedID) {
                    guard copiedID != nil else { return }
                    try? await Task.sleep(for: .seconds(2))
                    if !Task.isCancelled { copiedID = nil }
                }
                .foregroundStyle(Night.ice)
                .help("Run agy in Terminal as this account")
                IconButton("trash", "Remove account") { model.confirmingRemoveAgy = true }
                    .foregroundStyle(.white.opacity(0.75))
            }
        }
        .buttonStyle(.plain)
        .font(.system(size: 11, weight: .medium))
    }

    private var addPanel: some View {
        VStack(spacing: 8) {
            Spacer(minLength: 0)
            if model.agyMissing {
                Text("Antigravity CLI (agy) was not found on this Mac.")
                    .font(.system(size: 13, weight: .semibold))
                Text("Install agy, then refresh.")
                    .font(.system(size: 11))
                    .foregroundStyle(.white.opacity(0.75))
            }
            if let login = model.agyLogin {
                Text(login.message).font(.system(size: 13, weight: .semibold))
                ProgressView().controlSize(.small)
                HStack {
                    if let url = login.url {
                        Button("Open page") { NSWorkspace.shared.open(url) }
                        Button("Copy link") { model.copy(url.absoluteString) }
                    }
                    Button("Cancel") { model.cancelAgyLogin() }
                }
                Text("Wrong account in the browser? Copy the link into a private window.")
                    .font(.system(size: 10))
                    .foregroundStyle(.white.opacity(0.75))
            } else {
                Text("Add an Antigravity account").font(.system(size: 13, weight: .semibold))
                Button("Sign in with browser") { model.startAgyLogin() }
                    .buttonStyle(.borderedProminent).tint(Night.blue)
                if !model.hasSystemAgyAccount && model.hasSystemAgyLogin {
                    Button("Use this Mac's current Antigravity login") { model.addSystemAgyAccount() }
                }
            }
            if let error = model.agyLoginError {
                Text(error).font(.system(size: 10)).foregroundStyle(.orange).lineLimit(2)
            }
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity)
    }
}
