import SwiftUI

struct NotchView: View {
    @ObservedObject var model: AppModel
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var geometry: NotchGeometry { model.geometry }
    private var bodyWidth: CGFloat {
        if model.expanded { return Metrics.openWidth }
        return geometry.notchWidth + (model.showWings ? Metrics.wing * 2 : 0)
    }
    private var flare: CGFloat { model.expanded ? Metrics.openFlare : Metrics.closedFlare }
    private var openHeight: CGFloat { model.openHeight }
    private var height: CGFloat { model.expanded ? openHeight : geometry.notchHeight }

    private var expandAnimation: Animation? {
        guard !reduceMotion else { return nil }
        return model.expanded
            ? .spring(response: 0.36, dampingFraction: 0.86)
            : .spring(response: 0.30, dampingFraction: 0.94)
    }

    var body: some View {
        let shape = NotchShape(flare: flare, radius: model.expanded ? 24 : 10)
        ZStack(alignment: .top) {
            if model.expanded {
                openContent
                    .frame(width: Metrics.openWidth, height: openHeight, alignment: .top)
                    .transition(.opacity.combined(with: .scale(scale: 0.96, anchor: .top)))
            } else if model.showWings {
                closedContent.transition(.opacity)
            }
        }
        .frame(width: bodyWidth + flare * 2, height: height)
        .background {
            if model.expanded {
                NotchHalftoneBackground()
                    .overlay {
                        let midStop: CGFloat = switch model.tab {
                        case .controls: 0.69
                        case .codex: model.accounts.count > 1 ? 0.55 : 0.63
                        case .antigravity:
                            (model.agyAccounts.count > 1 || (model.selectedAgyStats?.groups.count ?? 0) > 1) ? 0.55 : 0.63
                        }
                        LinearGradient(stops: [
                            .init(color: .clear, location: 0.30),
                            .init(color: .black.opacity(0.65), location: 0.46),
                            .init(color: .black.opacity(0.69), location: midStop),
                            .init(color: .clear, location: model.tab == .controls ? 0.77 : 0.72),
                            .init(color: .clear, location: 0.79),
                            .init(color: .black.opacity(0.65), location: 0.89)
                        ], startPoint: .top, endPoint: .bottom)
                    }
                    .frame(width: Metrics.openWidth + Metrics.openFlare * 2, height: openHeight, alignment: .bottom)
                    .clipped()
                    .opacity((model.tab == .codex && model.isAddingAccount)
                             || (model.tab == .antigravity && model.isAddingAgyAccount) ? 0.4 : 1)
                    .transition(.opacity)
            }
        }
        .background(Color.black)
        .clipShape(shape)
        .animation(expandAnimation, value: model.expanded)
        .animation(reduceMotion ? nil : .spring(response: 0.34, dampingFraction: 0.88), value: openHeight)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .ignoresSafeArea()
        .foregroundStyle(.white)
        .tint(Night.sky)
        .environment(\.colorScheme, .dark)
    }

    // MARK: Closed

    private var closedContent: some View {
        let provider = model.effectiveWingProvider
        let remaining = model.closedWingRemaining
        return HStack(spacing: 0) {
            Group {
                if provider == .antigravity {
                    AntigravityMark(size: 16)
                } else {
                    CodexMark(size: 18)
                }
            }
            .frame(width: Metrics.wing)
            Color.clear.frame(width: geometry.notchWidth)
            HStack(spacing: 5) {
                LimitRing(remaining: remaining ?? 0, diameter: 13.5, lineWidth: 2.5)
                Text(remaining.map { "\($0)%" } ?? "–")
                    .font(.system(size: 11, weight: .semibold).monospacedDigit())
            }
            .frame(width: Metrics.wing)
        }
        .frame(height: geometry.notchHeight)
    }

    // MARK: Open

    private var openContent: some View {
        VStack(spacing: 0) {
            topBar
            VStack(alignment: .leading, spacing: 10) {
                switch model.tab {
                case .controls:
                    ControlPanel(model: model)
                case .codex:
                    CodexLimitsView(model: model)
                case .antigravity:
                    AntigravityLimitsView(model: model)
                }
            }
            .padding(.horizontal, 18)
            .padding(.top, 6)
            .padding(.bottom, 10)
        }
    }

    /// Nothing is drawn in the middle of this row, because the camera is there.
    private var topBar: some View {
        let side = (Metrics.openWidth - geometry.notchWidth) / 2
        return HStack(spacing: 0) {
            HStack(spacing: 2) {
                tabButton(.controls, "Mac controls") {
                    Image(systemName: "slider.horizontal.3")
                        .font(.system(size: 12, weight: .medium))
                }
                tabButton(.codex, "Codex limits") {
                    CodexMark(size: 16)
                }
                tabButton(.antigravity, "Antigravity limits") {
                    AntigravityMark(size: 15)
                }
            }
            .buttonStyle(.plain)
            .padding(.leading, 10)
            .frame(width: side, alignment: .leading)

            Color.clear.frame(width: geometry.notchWidth)

            HStack(spacing: 0) {
                switch model.tab {
                case .controls:
                    Text("Bezelane").font(.system(size: 12, weight: .semibold))
                        .lineLimit(1).minimumScaleFactor(0.85)
                case .codex:
                    IconButton(model.refreshing ? "hourglass" : "arrow.clockwise", "Refresh") {
                        Task { await model.refresh() }
                    }
                    .disabled(model.refreshing)
                    IconButton(model.adding ? "xmark" : "plus", model.adding ? "Back" : "Add account") {
                        model.confirmingRemove = false
                        model.adding.toggle()
                        model.loginError = nil
                    }
                    .disabled(model.login != nil || model.accounts.isEmpty)
                case .antigravity:
                    IconButton(model.refreshingAntigravity ? "hourglass" : "arrow.clockwise", "Refresh Antigravity") {
                        Task { await model.refreshAntigravity() }
                    }
                    .disabled(model.refreshingAntigravity)
                    IconButton(model.addingAgy ? "xmark" : "plus", model.addingAgy ? "Back" : "Add account") {
                        model.confirmingRemoveAgy = false
                        model.addingAgy.toggle()
                        if !model.addingAgy { model.agyLoginError = nil }
                    }
                    .disabled(model.agyLogin != nil || model.agyAccounts.isEmpty)
                }
                IconButton(model.pinned ? "pin.fill" : "pin", model.pinned ? "Unpin" : "Keep open") {
                    model.pinned.toggle()
                }
            }
            .foregroundStyle(Night.ice)
            .padding(.trailing, 12)
            .frame(width: side, alignment: .trailing)
        }
        .frame(height: max(geometry.notchHeight, 30))
    }

    private func tabButton<Label: View>(_ tab: NotchTab, _ label: String,
                                        @ViewBuilder icon: () -> Label) -> some View {
        let active = model.tab == tab
        return Button { model.selectTab(tab) } label: {
            icon()
                .frame(width: 27, height: 24)
                .background(active ? Night.sky.opacity(0.24) : .clear, in: Capsule())
                .contentShape(Capsule())
        }
        .accessibilityAddTraits(active ? .isSelected : [])
        .accessibilityLabel(label)
        .help(label)
    }
}
