import SwiftUI

struct AntigravityLimitsView: View {
    @ObservedObject var model: AppModel
    @State private var copied = false

    private var stats: AntigravityStats { model.antigravity }

    private var activeGroup: AntigravityGroup? {
        if let name = model.selectedAntigravityGroup,
           let hit = stats.groups.first(where: { $0.name == name }) {
            return hit
        }
        return stats.groups.first
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            header
            if let group = activeGroup, !group.buckets.isEmpty {
                HStack(spacing: 12) {
                    ForEach(group.buckets) { bucket in
                        LimitWindowRow(
                            remaining: bucket.remaining,
                            title: bucket.windowTitle,
                            resetText: Format.reset(bucket.resetsAt),
                            diameter: stats.groups.count > 1 ? 54 : 70
                        )
                    }
                }
                .padding(.vertical, stats.groups.count > 1 ? 3 : 14)
            } else {
                Text(emptyMessage)
                    .font(.system(size: 12))
                    .foregroundStyle(.white.opacity(0.75))
                    .frame(height: 60)
            }
            if stats.groups.count > 1 { groupSwitcher }
            footer
                .frame(maxHeight: .infinity, alignment: .bottom)
        }
        .onChange(of: model.expanded) { _, _ in copied = false }
    }

    private var emptyMessage: String {
        if model.agyMissing {
            return "Antigravity CLI (agy) not found. Install agy, then refresh."
        }
        if let error = stats.error {
            return error
        }
        return model.refreshingAntigravity ? "Loading Antigravity limits…" : "No limits available"
    }

    private var header: some View {
        HStack(spacing: 10) {
            PixelAvatar(seedKey: stats.account?.email ?? "antigravity", imageURL: nil, size: 36)
            VStack(alignment: .leading, spacing: 2) {
                Text(stats.account?.shortName ?? "Antigravity")
                    .font(.system(size: 16, weight: .semibold)).tracking(-0.5)
                if let email = stats.account?.email {
                    Text(email).font(.system(size: 11)).foregroundStyle(.white.opacity(0.75))
                        .truncationMode(.middle).help(email)
                }
            }
            .lineLimit(1)
            Spacer(minLength: 0)
            if let badge = activeGroup?.name ?? stats.account?.authMethod, !badge.isEmpty {
                Text(badge)
                    .font(.system(size: 10, weight: .medium, design: .monospaced))
                    .foregroundStyle(Night.ice)
                    .padding(.horizontal, 10).padding(.vertical, 5)
                    .background(Night.black.opacity(0.72), in: Capsule())
                    .overlay(Capsule().strokeBorder(Night.ice.opacity(0.5), lineWidth: 0.7))
                    .fixedSize()
                    .help(activeGroup?.description ?? stats.account?.authMethod ?? "")
            }
        }
    }

    private var groupSwitcher: some View {
        let buttons = HStack(spacing: 6) {
            ForEach(stats.groups) { group in
                let active = group.name == activeGroup?.name
                Button { model.selectedAntigravityGroup = group.name } label: {
                    Text(group.name)
                        .font(.system(size: 10, weight: .medium))
                        .padding(.horizontal, 10).padding(.vertical, 5)
                        .background(active ? Night.sky.opacity(0.24) : Night.black.opacity(0.72), in: Capsule())
                        .overlay(Capsule().strokeBorder(active ? Night.sky : Night.ice.opacity(0.25), lineWidth: 1))
                }
                .buttonStyle(.plain)
                .help(group.description)
            }
        }
        return ViewThatFits(in: .horizontal) {
            buttons.fixedSize()
            ScrollView(.horizontal, showsIndicators: false) { buttons }
        }
        .frame(height: 32)
    }

    private var footer: some View {
        let command = stats.account == nil ? "agy login" : "agy usage"
        return HStack(spacing: 10) {
            if let error = stats.error {
                Text(error).foregroundStyle(.orange).lineLimit(1).help(error)
            } else if let updated = stats.updated {
                Text("Updated \(updated, style: .time)")
                    .font(.system(size: 10, design: .monospaced))
                    .foregroundStyle(.white.opacity(0.75))
                    .lineLimit(1)
            }
            Spacer()
            Button {
                model.copy(command)
                copied = true
            } label: {
                Label(copied ? "Copied" : "Copy \(command)",
                      systemImage: copied ? "checkmark" : "doc.on.doc")
            }
            .task(id: copied) {
                guard copied else { return }
                try? await Task.sleep(for: .seconds(2))
                if !Task.isCancelled { copied = false }
            }
            .foregroundStyle(Night.ice)
            .help("Run \(command) in Terminal")
        }
        .buttonStyle(.plain)
        .font(.system(size: 11, weight: .medium))
    }
}
