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
            LAHeroCard(glyph: "shippingbox.fill", label: a.carrier.isEmpty ? a.title : a.title + " · " + a.carrier, tint: Self.tint) {
                Text(s.headline)
            } secondary: {
                Text(s.etaText ?? Self.updated(s))
            } badge: {
                LABadge(symbol: s.step >= 3 ? "checkmark" : "shippingbox.fill", tint: Self.tint)
            } bar: {
                LASteps(step: LiveActivityText.clampedStep(s.step), labels: LiveActivityText.packageSteps, tint: Self.tint, showLabels: false)
            } strip: {
                Text(Self.strip(a, s)).privacySensitive()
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

    /// Bottom strip: "AirPods Pro +1 · +2 more", else the step name.
    static func strip(_ a: PackageActivityAttributes, _ s: PackageActivityAttributes.ContentState) -> String {
        let parts = [a.items, LiveActivityText.moreLine(s.moreCount) ?? ""].filter { !$0.isEmpty }
        return parts.isEmpty ? LiveActivityText.packageSteps[LiveActivityText.clampedStep(s.step)] : parts.joined(separator: " · ")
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
            LAHeroCard(glyph: "leaf.fill", label: "Lawn Bros · Route day", tint: Self.tint, isPrivate: true,
                       showsChevron: s.currentJobId == nil || s.finished) {
                Text(Self.title(s)).privacySensitive()
            } secondary: {
                Text(Self.subtitle(s) ?? LiveActivityText.jobLine(position: s.position, total: s.total, finished: s.finished))
            } badge: {
                if s.finished {
                    LABadge(symbol: "checkmark", tint: Self.tint)
                } else {
                    VStack(alignment: .trailing, spacing: 0) {
                        Text("On route").font(.caption2).foregroundStyle(.secondary)
                        Text(timerInterval: a.startedAt...Date.distantFuture, countsDown: false)
                            .font(.system(.title3, design: .rounded, weight: .semibold)).monospacedDigit()
                            .foregroundStyle(Self.tint).multilineTextAlignment(.trailing).frame(maxWidth: 90, alignment: .trailing)
                    }
                }
            } bar: {
                LABar(value: LiveActivityText.routeProgress(done: s.done, total: s.total), tint: Self.tint)
            } strip: {
                Text(Self.caption(s) ?? "").privacySensitive()
                if let id = s.currentJobId, !s.finished {
                    Spacer(minLength: 4)
                    Button(intent: CompleteRouteJobIntent(jobId: id)) {
                        LAStripButton(title: "Done", symbol: "checkmark", tint: Self.tint)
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

// MARK: - Next up (next event or reminder)

/// "Next up · School", "Dentist", "In 17:59 · **2:30–3:15 PM**", a bar filling toward the start, and the
/// place / calendar in the strip. Started by the app up to an hour before; ended at the start.
struct EventLiveActivity: Widget {
    static func tint(_ a: EventActivityAttributes) -> Color {
        LAStyle.color(hex: a.colorHex, fallback: a.isReminder == true ? LAStyle.reminderTint : LAStyle.eventTint)
    }
    static func glyph(_ a: EventActivityAttributes) -> String { a.isReminder == true ? "checklist" : "calendar" }
    static func url(_ a: EventActivityAttributes) -> URL? { URL(string: a.isReminder == true ? "forge://reminders" : "forge://home") }
    static func label(_ a: EventActivityAttributes) -> String {
        let c = a.calendarTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        return c.isEmpty ? "Next up" : "Next up · " + c
    }

    var body: some WidgetConfiguration {
        ActivityConfiguration(for: EventActivityAttributes.self) { context in
            let a = context.attributes, s = context.state
            let tint = Self.tint(a)
            let now = Date()
            let lead = s.start.addingTimeInterval(-NextUpWindow.lead)
            LAHeroCard(glyph: Self.glyph(a), label: Self.label(a), tint: tint) {
                Text(a.title)
            } secondary: {
                NextUpWhen(start: s.start, end: s.end, now: now)
            } badge: {
                LABadge(symbol: Self.glyph(a), tint: tint)
            } bar: {
                LATimeBar(range: lead...max(lead.addingTimeInterval(1), s.start), tint: tint)
            } strip: {
                Text(LiveActivityText.nextUpStrip(location: s.location, source: a.calendarTitle, isReminder: a.isReminder == true))
            }
            .widgetURL(Self.url(a))
        } dynamicIsland: { context in
            let a = context.attributes, s = context.state
            let tint = Self.tint(a)
            let now = Date()
            return DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    LABadge(symbol: Self.glyph(a), tint: tint, size: 40).padding(.leading, 4)
                }
                DynamicIslandExpandedRegion(.center) {
                    LAIslandCenter(label: Self.label(a), tint: tint) { Text(a.title) }
                }
                DynamicIslandExpandedRegion(.trailing) {
                    if now < s.start {
                        Text(timerInterval: now...s.start, countsDown: true)
                            .font(.callout.weight(.semibold)).monospacedDigit().foregroundStyle(tint)
                            .multilineTextAlignment(.trailing).frame(width: 64).padding(.trailing, 4)
                    } else {
                        Text("Now").font(.callout.weight(.semibold)).foregroundStyle(tint).padding(.trailing, 4)
                    }
                }
                DynamicIslandExpandedRegion(.bottom) {
                    Text(LiveActivityText.nextUpStrip(location: s.location, source: LiveActivityText.nextUpTime(start: s.start, end: s.end),
                                                      isReminder: a.isReminder == true))
                        .font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
            } compactLeading: {
                Image(systemName: Self.glyph(a)).foregroundStyle(tint)
            } compactTrailing: {
                if now < s.start {
                    Text(timerInterval: now...s.start, countsDown: true)
                        .monospacedDigit().multilineTextAlignment(.trailing).frame(width: 44)
                } else {
                    Text("Now").font(.caption.weight(.semibold))
                }
            } minimal: {
                Image(systemName: Self.glyph(a)).foregroundStyle(tint)
            }
            .widgetURL(Self.url(a))
        }
    }
}

/// How far ahead the bar starts (matches the app's Next up window).
enum NextUpWindow {
    static let lead: TimeInterval = 60 * 60
}

/// "In 17:59 · **2:30–3:15 PM**" (live countdown), then "Now · **2:30 PM**".
private struct NextUpWhen: View {
    let start: Date
    let end: Date
    let now: Date

    var body: some View {
        HStack(spacing: 4) {
            if now < start {
                Text("In")
                Text(timerInterval: now...start, countsDown: true)
                    .monospacedDigit().fontWeight(.bold).foregroundStyle(.primary)
                    .frame(width: 52, alignment: .leading)
            } else {
                Text("Now")
            }
            Text("·")
            Text(LiveActivityText.nextUpTime(start: start, end: end)).fontWeight(.bold).foregroundStyle(.primary)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(LiveActivityText.nextUpSentence(title: "", start: start, end: end, now: now))
    }
}
