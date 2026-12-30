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

    var body: some View {
        let shape = NotchShape(flare: flare, radius: model.expanded ? 24 : 10)
        ZStack(alignment: .top) {
            if model.expanded {
                openContent
                    .frame(width: Metrics.openWidth, height: openHeight, alignment: .top)
                    .transition(.opacity)
            } else if model.showWings {
                closedContent.transition(.opacity)
            }
        }
        .frame(width: bodyWidth + flare * 2, height: height)
        .background {
            if model.expanded {
                NotchHalftoneBackground()
                    .overlay {
                        // The reset labels sit lower when there is no account switcher.
                        LinearGradient(stops: [
                            .init(color: .clear, location: 0.30),
                            .init(color: .black.opacity(0.65), location: 0.46),
                            .init(color: .black.opacity(0.69), location: model.controls ? 0.69 : (model.accounts.count > 1 ? 0.55 : 0.63)),
                            .init(color: .clear, location: model.controls ? 0.77 : 0.72),
                            .init(color: .clear, location: 0.79),
                            .init(color: .black.opacity(0.65), location: 0.89)
                        ], startPoint: .top, endPoint: .bottom)
                    }
                    .frame(width: Metrics.openWidth + Metrics.openFlare * 2, height: openHeight)
                    .opacity(!model.controls && model.isAddingAccount ? 0.4 : 1)
                    .transition(.opacity)
            }
        }
        .background(Color.black)
        .clipShape(shape)
        .animation(reduceMotion ? nil : .spring(response: 0.32, dampingFraction: 0.92), value: model.expanded)
        .animation(reduceMotion ? nil : .spring(response: 0.32, dampingFraction: 0.92), value: openHeight)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .ignoresSafeArea()
        .foregroundStyle(.white)
        .tint(Night.sky)
        .environment(\.colorScheme, .dark)
    }

    // MARK: Closed

    private var closedContent: some View {
        let window = model.selected.flatMap { model.stats[$0.id]?.tightest }
        return HStack(spacing: 0) {
            CodexMark()
                .frame(width: Metrics.wing)
            Color.clear.frame(width: geometry.notchWidth)
            HStack(spacing: 5) {
                LimitRing(remaining: window?.remaining ?? 0, diameter: 13.5, lineWidth: 2.5)
                Text(window.map { "\($0.remaining)%" } ?? "–")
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
                if model.controls {
                    ControlPanel(model: model)
                } else {
                    CodexLimitsView(model: model)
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
            HStack(spacing: 4) {
                Button { model.controls = true; model.confirmingRemove = false } label: {
                    Image(systemName: "slider.horizontal.3")
                        .frame(width: 32, height: 25)
                        .background(model.controls ? Night.sky.opacity(0.24) : .clear, in: Capsule())
                }
                .accessibilityAddTraits(model.controls ? .isSelected : [])
                .accessibilityLabel("Mac controls").help("Mac controls")
                Button { model.controls = false } label: {
                    CodexMark().frame(width: 32, height: 25)
                        .background(model.controls ? .clear : Night.sky.opacity(0.24), in: Capsule())
                }
                .accessibilityAddTraits(model.controls ? [] : .isSelected)
                .help("Codex limits")
            }
            .buttonStyle(.plain)
            .padding(.leading, 14)
            .frame(width: side, alignment: .leading)

            Color.clear.frame(width: geometry.notchWidth)

            HStack(spacing: 0) {
                if model.controls {
                    Text("Bezelane").font(.system(size: 12, weight: .semibold))
                        .lineLimit(1).minimumScaleFactor(0.85)
                } else {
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
}
