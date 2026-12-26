import ActivityKit
import AppIntents
import SwiftUI
import WidgetKit

// Live Activities for a package on its way, a Lawn Bros route day and the next calendar event.
// Started and updated by the app (Life/LiveActivity/MoreLiveActivityControllers.swift); drawn here in
// the shared Forge card style (LiveActivityStyle.swift). Customers and item names are privacySensitive.

struct MoreLiveActivitiesBundle: WidgetBundle {
    var body: some Widget {
        PackageLiveActivity()
        RouteDayLiveActivity()
        EventLiveActivity()
    }
}

// MARK: - Package

struct PackageLiveActivity: Widget {
    private static let tint = LAStyle.packageTint
    private static let url = WidgetDeepLinkURL.make("packages")

    var body: some WidgetConfiguration {
        ActivityConfiguration(for: PackageActivityAttributes.self) { context in
            let a = context.attributes, s = context.state
            LACard(title: s.headline, subtitle: s.etaText ?? Self.updated(s), caption: Self.caption(a, s), isPrivate: true) {
                VStack(alignment: .trailing, spacing: 2) {
                    Image(systemName: s.step >= 3 ? "checkmark.circle.fill" : "shippingbox.fill")
                        .font(LAStyle.bigFont).foregroundStyle(Self.tint)
                    if !a.carrier.isEmpty { Text(a.carrier).font(.caption2).foregroundStyle(.secondary) }
                }
                .accessibilityHidden(true)
            } bar: {
                LASteps(step: LiveActivityText.clampedStep(s.step), labels: LiveActivityText.packageSteps, tint: Self.tint)
            } footer: {
                EmptyView()
            }
            .widgetURL(Self.url)
        } dynamicIsland: { context in
            let a = context.attributes, s = context.state
            return DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    Label(a.title, systemImage: "shippingbox").font(.caption).lineLimit(1)
                }
                DynamicIslandExpandedRegion(.trailing) {
                    Text(s.headline).font(.caption.weight(.semibold)).foregroundStyle(Self.tint).lineLimit(1)
                }
                DynamicIslandExpandedRegion(.bottom) {
                    VStack(alignment: .leading, spacing: 6) {
                        if let line = s.etaText ?? Self.caption(a, s) {
                            Text(line).font(.caption).foregroundStyle(.secondary).lineLimit(1).privacySensitive()
                        }
                        LASteps(step: LiveActivityText.clampedStep(s.step), labels: LiveActivityText.packageSteps, tint: Self.tint)
                    }
                }
            } compactLeading: {
                Image(systemName: "shippingbox.fill").foregroundStyle(Self.tint)
            } compactTrailing: {
                Text(Self.compact(s)).font(.caption.weight(.semibold)).lineLimit(1).frame(maxWidth: 64)
            } minimal: {
                Image(systemName: s.step >= 3 ? "checkmark.circle.fill" : "shippingbox.fill").foregroundStyle(Self.tint)
            }
            .widgetURL(Self.url)
        }
    }

    /// "Amazon · AirPods Pro +1 · +2 more".
    static func caption(_ a: PackageActivityAttributes, _ s: PackageActivityAttributes.ContentState) -> String? {
        let parts = [a.title, a.items, LiveActivityText.moreLine(s.moreCount) ?? ""].filter { !$0.isEmpty }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    static func updated(_ s: PackageActivityAttributes.ContentState) -> String {
        "Updated " + LiveActivityText.time(s.updatedAt)
    }

    static func compact(_ s: PackageActivityAttributes.ContentState) -> String {
        switch LiveActivityText.clampedStep(s.step) {
        case 3: return "Delivered"
        case 2: return "Today"
        case 1: return "Shipped"
        default: return "Ordered"
        }
    }
}

// MARK: - Lawn Bros route day

struct RouteDayLiveActivity: Widget {
    private static let tint = LAStyle.routeTint

    var body: some WidgetConfiguration {
        ActivityConfiguration(for: RouteDayActivityAttributes.self) { context in
            let a = context.attributes, s = context.state
            LACard(title: Self.title(s), subtitle: Self.subtitle(s), caption: Self.caption(s), isPrivate: true) {
                if s.finished {
                    LAValue(text: "\(s.done)/\(s.total)", label: "Done", tint: Self.tint)
                } else {
                    LATimer(range: a.startedAt...max(a.startedAt, Date.distantFuture), countsDown: false, label: "On route")
                }
            } bar: {
                LABar(value: LiveActivityText.routeProgress(done: s.done, total: s.total), tint: Self.tint)
            } footer: {
                if let id = s.currentJobId, !s.finished {
                    Button(intent: CompleteRouteJobIntent(jobId: id)) {
                        LAPill(title: "Done", symbol: "checkmark", tint: Self.tint)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Mark \(s.stopName ?? "this job") done")
                }
            }
            .widgetURL(Self.url(s))
        } dynamicIsland: { context in
            let s = context.state
            return DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(Self.title(s)).font(.caption.weight(.semibold)).lineLimit(1).privacySensitive()
                        if let sub = Self.subtitle(s) {
                            Text(sub).font(.caption2).foregroundStyle(.secondary).lineLimit(1).privacySensitive()
                        }
                    }
                    .padding(.leading, 4)
                }
                DynamicIslandExpandedRegion(.trailing) {
                    Text("\(s.finished ? s.done : s.position)/\(s.total)")
                        .font(LAStyle.bigFont).monospacedDigit().foregroundStyle(Self.tint).padding(.trailing, 4)
                }
                DynamicIslandExpandedRegion(.bottom) {
                    VStack(spacing: 6) {
                        LABar(value: LiveActivityText.routeProgress(done: s.done, total: s.total), tint: Self.tint)
                        if let id = s.currentJobId, !s.finished {
                            Button(intent: CompleteRouteJobIntent(jobId: id)) {
                                LAPill(title: "Done", symbol: "checkmark", tint: Self.tint)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            } compactLeading: {
                Image(systemName: "leaf.fill").foregroundStyle(Self.tint)
            } compactTrailing: {
                Text("\(s.finished ? s.done : s.position)/\(s.total)").font(.caption.weight(.semibold)).monospacedDigit()
            } minimal: {
                Image(systemName: s.finished ? "checkmark.circle.fill" : "leaf.fill").foregroundStyle(Self.tint)
            }
            .widgetURL(Self.url(s))
        }
    }

    static func title(_ s: RouteDayActivityAttributes.ContentState) -> String {
        s.finished ? "Route done" : (s.stopName ?? "Next stop")
    }

    static func subtitle(_ s: RouteDayActivityAttributes.ContentState) -> String? {
        if s.finished { return LiveActivityText.earnedLine(earned: s.earned, expected: s.expected) }
        let parts = [s.stopAddress, s.service].compactMap { $0 }.filter { !$0.isEmpty }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    /// "Job 2 of 5 · $120 of $300".
    static func caption(_ s: RouteDayActivityAttributes.ContentState) -> String? {
        if s.finished { return LiveActivityText.jobLine(position: s.position, total: s.total, finished: true) }
        let parts = [LiveActivityText.jobLine(position: s.position, total: s.total, finished: false),
                     LiveActivityText.earnedLine(earned: s.earned, expected: s.expected)].compactMap { $0 }
        return parts.joined(separator: " · ")
    }

    static func url(_ s: RouteDayActivityAttributes.ContentState) -> URL {
        if let id = s.currentJobId { return WidgetDeepLinkURL.make("lawnbros", "job", id) }
        return WidgetDeepLinkURL.make("lawnbros")
    }
}

// MARK: - Next event

struct EventLiveActivity: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: EventActivityAttributes.self) { context in
            let a = context.attributes, s = context.state
            let tint = LAStyle.color(hex: a.colorHex, fallback: LAStyle.eventTint)
            let now = Date()
            LACard(title: a.title, subtitle: LiveActivityText.eventSubtitle(location: s.location, start: s.start, end: s.end),
                   caption: a.calendarTitle.isEmpty ? nil : a.calendarTitle) {
                if now < s.start {
                    LATimer(range: now...s.start, countsDown: true, tint: tint, label: "Starts in")
                } else {
                    LAValue(text: "Now", label: "Started " + LiveActivityText.time(s.start), tint: tint)
                }
            } bar: {
                LATimeBar(range: s.start.addingTimeInterval(-30 * 60)...max(s.start.addingTimeInterval(-30 * 60 + 1), s.start), tint: tint)
            } footer: {
                EmptyView()
            }
            .widgetURL(URL(string: "forge://home"))
        } dynamicIsland: { context in
            let a = context.attributes, s = context.state
            let tint = LAStyle.color(hex: a.colorHex, fallback: LAStyle.eventTint)
            let now = Date()
            return DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    Label(a.title, systemImage: "calendar").font(.caption).lineLimit(1)
                }
                DynamicIslandExpandedRegion(.trailing) {
                    if now < s.start {
                        Text(timerInterval: now...s.start, countsDown: true).monospacedDigit().foregroundStyle(tint).frame(width: 64)
                    } else {
                        Text("Now").font(.caption.weight(.semibold)).foregroundStyle(tint)
                    }
                }
                DynamicIslandExpandedRegion(.bottom) {
                    Text(LiveActivityText.eventSubtitle(location: s.location, start: s.start, end: s.end))
                        .font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
            } compactLeading: {
                Image(systemName: "calendar").foregroundStyle(tint)
            } compactTrailing: {
                if now < s.start {
                    Text(timerInterval: now...s.start, countsDown: true).monospacedDigit().frame(width: 44)
                } else {
                    Text("Now").font(.caption.weight(.semibold))
                }
            } minimal: {
                Image(systemName: "calendar").foregroundStyle(tint)
            }
            .widgetURL(URL(string: "forge://home"))
        }
    }
}
