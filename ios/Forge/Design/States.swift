import SwiftUI

// Loading, empty, stale and error states. Every widget and screen uses these instead of a blank,
// a giant "0" or a "–". Never show made-up numbers: when data is missing say so and offer the fix.

// MARK: - Skeleton

/// Placeholder blocks while something loads. Shimmers softly (static with Reduce Motion).
///
///     DSSkeleton(lines: 3)                     // title + 2 lines
///     DSSkeleton(lines: 2, showsHero: true)    // hero number + lines
struct DSSkeleton: View {
    var lines: Int = 3
    var showsHero = false
    var showsBadge = true

    var body: some View {
        VStack(alignment: .leading, spacing: DS.Space.s) {
            if showsBadge {
                HStack(spacing: DS.Space.s) {
                    block(width: 32, height: 32, radius: DS.Radius.badge)
                    block(width: 90, height: 14)
                }
            }
            if showsHero { block(width: 120, height: 34, radius: 8) }
            ForEach(0..<max(0, lines), id: \.self) { i in
                block(width: nil, height: 12)
                    .frame(maxWidth: i == lines - 1 && lines > 1 ? CGFloat(160) : .infinity, alignment: .leading)
            }
        }
        .dsShimmer()
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Loading")
    }

    private func block(width: CGFloat?, height: CGFloat, radius: CGFloat = 5) -> some View {
        RoundedRectangle(cornerRadius: radius, style: .continuous)
            .fill(DS.Palette.raised)
            .frame(width: width, height: height)
            .frame(maxWidth: width == nil ? .infinity : nil, alignment: .leading)
    }
}

extension View {
    /// Redacts real content into skeleton blocks while `active` (keeps the layout, no jump on load).
    func dsSkeleton(_ active: Bool) -> some View {
        self.redacted(reason: active ? .placeholder : [])
            .modifier(DSShimmer(active: active))
            .allowsHitTesting(!active)
    }

    /// The skeleton shimmer on its own.
    func dsShimmer(_ active: Bool = true) -> some View { modifier(DSShimmer(active: active)) }
}

/// A soft highlight that sweeps across while loading. Off with Reduce Motion.
struct DSShimmer: ViewModifier {
    var active = true
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var phase: CGFloat = -1

    func body(content: Content) -> some View {
        if active && !reduceMotion {
            content
                .overlay {
                    GeometryReader { geo in
                        LinearGradient(colors: [.clear, Color.white.opacity(0.18), .clear], startPoint: .leading, endPoint: .trailing)
                            .frame(width: geo.size.width * 0.6)
                            .offset(x: phase * geo.size.width * 1.4)
                    }
                    .allowsHitTesting(false)
                    .clipped()
                }
                .onAppear {
                    withAnimation(.linear(duration: DS.Motion.shimmerDuration).repeatForever(autoreverses: false)) { phase = 1 }
                }
        } else {
            content
        }
    }
}

// MARK: - Empty

/// A short, friendly empty state with one button. Use instead of a "0" or "–".
///
///     DSEmptyState(symbol: "drop", title: "No water logged today", actionTitle: "Log 16 oz",
///                  color: DS.Palette.area(.nutrition)) { log() }
///     DSEmptyState(symbol: "flame", title: "No habits yet", compact: true, actionTitle: "Add first habit") { add() }
struct DSEmptyState: View {
    let symbol: String
    let title: String
    var message: String? = nil
    var color: Color = DS.Palette.accent
    /// Small widgets: badge + title inline, button below, left-aligned.
    var compact = false
    var actionTitle: String? = nil
    var action: (() -> Void)? = nil

    var body: some View {
        if compact {
            VStack(alignment: .leading, spacing: DS.Space.s) {
                HStack(spacing: DS.Space.s) {
                    DSIconBadge(symbol: symbol, color: color, size: .small)
                    Text(title).font(DS.Typo.secondary.weight(.semibold)).dsLineLimit(2)
                }
                if let message { Text(message).font(DS.Typo.caption).foregroundStyle(DS.Palette.secondary).dsLineLimit(2) }
                button(size: .small)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        } else {
            VStack(spacing: DS.Space.sm) {
                DSIconBadge(symbol: symbol, color: color, size: .large)
                Text(title).font(DS.Typo.bodyEmphasis).multilineTextAlignment(.center)
                if let message {
                    Text(message).font(DS.Typo.secondary).foregroundStyle(DS.Palette.secondary).multilineTextAlignment(.center)
                }
                button(size: .regular).padding(.top, DS.Space.xs)
            }
            .frame(maxWidth: .infinity)
            .padding(DS.Space.l)
        }
    }

    @ViewBuilder private func button(size: DSButtonStyle.Size) -> some View {
        if let actionTitle, let action {
            Button(actionTitle, action: action)
                .buttonStyle(DSButtonStyle(kind: .secondary, color: color, size: size, fullWidth: false))
        }
    }
}

// MARK: - Stale

/// "Updated 2h ago". Turns into an attention label once older than `staleAfter`; "Never updated" when nil.
/// Refreshes itself every minute.
///
///     DSStaleLabel(updated: store.lastSynced)
///     DSStaleLabel(updated: health.lastSample, staleAfter: 6 * 3600, prefix: "Last sample")
struct DSStaleLabel: View {
    let updated: Date?
    /// Seconds after which the data counts as stale.
    var staleAfter: TimeInterval = 3600
    var prefix: String = "Updated"

    var body: some View {
        TimelineView(.periodic(from: .now, by: 60)) { context in
            let stale = updated.map { context.date.timeIntervalSince($0) > staleAfter } ?? true
            Label(text(now: context.date), systemImage: stale ? "clock.badge.exclamationmark" : "clock")
                .labelStyle(.titleAndIcon)
                .font(DS.Typo.caption)
                .foregroundStyle(stale ? DS.Palette.warning : DS.Palette.secondary)
                .lineLimit(1)
        }
    }

    private func text(now: Date) -> String {
        guard let updated else { return "Never updated" }
        if now.timeIntervalSince(updated) < 60 { return "\(prefix) just now" }
        return "\(prefix) " + updated.formatted(.relative(presentation: .numeric, unitsStyle: .abbreviated))
    }
}

// MARK: - Error

/// An error with one retry. Says what failed in plain words; red icon (a problem), never a red wall.
///
///     DSErrorState(title: "Couldn't load Lawn Bros", message: "Check your connection.") { await reload() }
///     DSErrorState(title: "Sync failed", compact: true) { await sync() }
struct DSErrorState: View {
    let title: String
    var message: String? = nil
    var compact = false
    var retryTitle = "Try again"
    var retry: (() async -> Void)? = nil

    @State private var retrying = false

    init(title: String, message: String? = nil, compact: Bool = false, retryTitle: String = "Try again",
         retry: (() async -> Void)? = nil) {
        self.title = title
        self.message = message
        self.compact = compact
        self.retryTitle = retryTitle
        self.retry = retry
    }

    var body: some View {
        if compact {
            HStack(spacing: DS.Space.s) {
                Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(DS.Palette.critical)
                VStack(alignment: .leading, spacing: DS.Space.xxs) {
                    Text(title).font(DS.Typo.secondary.weight(.semibold)).dsLineLimit(2)
                    if let message { Text(message).font(DS.Typo.caption).foregroundStyle(DS.Palette.secondary).dsLineLimit(2) }
                }
                Spacer(minLength: DS.Space.s)
                retryButton(size: .small)
            }
        } else {
            VStack(spacing: DS.Space.sm) {
                DSIconBadge(symbol: "exclamationmark.triangle", color: DS.Palette.critical, size: .large)
                Text(title).font(DS.Typo.bodyEmphasis).multilineTextAlignment(.center)
                if let message {
                    Text(message).font(DS.Typo.secondary).foregroundStyle(DS.Palette.secondary).multilineTextAlignment(.center)
                }
                retryButton(size: .regular)
            }
            .frame(maxWidth: .infinity)
            .padding(DS.Space.l)
        }
    }

    @ViewBuilder private func retryButton(size: DSButtonStyle.Size) -> some View {
        if let retry {
            Button(retryTitle) {
                retrying = true
                Task {
                    await retry()
                    retrying = false
                }
            }
            .buttonStyle(DSButtonStyle(kind: .secondary, size: size, fullWidth: false))
            .dsLoading(retrying)
        }
    }
}
