import SwiftUI

// Small Lawn Bros pieces: the scrolling section tabs, call/text buttons for a row, a row layout
// that wraps long names and addresses to two lines, and the test-lead suggestion and toggle.
// Calls and texts only open Phone or Messages with the words filled in: you press send.

/// The section tabs: one equal-width row when every label fits, otherwise a scrolling row (with a
/// trailing fade so more tabs read as "scroll") that keeps the selected tab in view. Labels never
/// shrink or clip ("Customers", "Money").
struct LBTabRow: View {
    @Binding var tab: LBTab
    let accent: Color

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: DS.Space.s) {
                ForEach(LBTab.allCases) { t in chip(t, fill: true) }
            }
            .padding(.horizontal, DS.Space.xs)

            ScrollViewReader { proxy in
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: DS.Space.s) {
                        ForEach(LBTab.allCases) { t in chip(t, fill: false).id(t) }
                    }
                    .padding(.horizontal, DS.Space.xs)
                    .padding(.trailing, DS.Space.l)
                }
                .mask(
                    HStack(spacing: 0) {
                        Color.black
                        LinearGradient(colors: [.black, .clear], startPoint: .leading, endPoint: .trailing).frame(width: 24)
                    }
                )
                .onAppear { proxy.scrollTo(tab, anchor: .center) }
                .onChange(of: tab) { _, t in withAnimation(DS.Motion.quick) { proxy.scrollTo(t, anchor: .center) } }
            }
        }
    }

    private func chip(_ t: LBTab, fill: Bool) -> some View {
        let on = t == tab
        return Button { withAnimation(DS.Motion.quick) { tab = t } } label: {
            Text(t.rawValue)
                .font(DS.Typo.caption.weight(on ? .semibold : .regular))
                .lineLimit(1)
                .fixedSize()
                .padding(.horizontal, DS.Space.m)
                .padding(.vertical, DS.Space.s)
                .frame(maxWidth: fill ? .infinity : nil)
                .foregroundStyle(on ? Color.white : DS.Palette.primary)
                .background(on ? accent : DS.Palette.surface, in: Capsule())
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(on ? .isSelected : [])
    }
}

/// Call and Text icons for a lead or customer row (hidden without a phone number).
struct LBCallTextButtons: View {
    let phone: String
    /// Filled into Messages; you still press send.
    var text: String? = nil
    var showCall = true
    @Environment(\.openURL) private var openURL

    var body: some View {
        if !LawnBrosLogic.digits(phone).isEmpty {
            HStack(spacing: DS.Space.xs) {
                if showCall, let tel = LawnBrosLogic.telURL(phone) {
                    icon("phone", "Call") { openURL(tel) }
                }
                if let sms = LawnBrosLogic.smsURL(phone, body: text) {
                    icon("message", "Text") { openURL(sms) }
                }
            }
        }
    }

    private func icon(_ symbol: String, _ label: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.body.weight(DS.symbolWeight))
                .foregroundStyle(DS.Palette.accent)
                .frame(width: 36, height: 36)
                .background(DS.Palette.accent.opacity(0.12), in: Circle())
                .frame(minWidth: 44, minHeight: 44)   // 44 pt touch target around the 36 pt badge
                .contentShape(Rectangle())
        }
        .buttonStyle(.borderless)
        .accessibilityLabel(label)
    }
}

/// Call and Text for a row without putting more controls on it: long-press menu and a leading swipe.
/// Both only open Phone / Messages (the text prefilled); nothing is sent. No phone, no actions.
struct LBContactActions: ViewModifier {
    let phone: String
    var text: String? = nil
    @Environment(\.openURL) private var openURL

    func body(content: Content) -> some View {
        let tel = LawnBrosLogic.digits(phone).isEmpty ? nil : LawnBrosLogic.telURL(phone)
        let sms = LawnBrosLogic.digits(phone).isEmpty ? nil : LawnBrosLogic.smsURL(phone, body: text)
        if tel == nil && sms == nil {
            content
        } else {
            content
                .contextMenu {
                    if let tel { Button("Call", systemImage: "phone") { openURL(tel) } }
                    if let sms { Button("Text", systemImage: "message") { openURL(sms) } }
                }
                .swipeActions(edge: .leading) {
                    if let sms { Button("Text", systemImage: "message") { openURL(sms) }.tint(DS.Palette.accent) }
                    if let tel { Button("Call", systemImage: "phone") { openURL(tel) }.tint(DS.Palette.positive) }
                }
        }
    }
}

extension View {
    /// Call / Text in the long-press menu and a leading swipe (opens Phone or Messages; you press send).
    func lbContactActions(phone: String, text: String? = nil) -> some View {
        modifier(LBContactActions(phone: phone, text: text))
    }
}

/// A row like `ListRow`, but the title and subtitle both wrap to two lines (long addresses).
struct LBWrapRow<Trailing: View>: View {
    let title: String
    var subtitle: String? = nil
    var symbol: String? = nil
    var accent: Color = DS.Palette.secondary
    var dimmed = false
    @ViewBuilder var trailing: Trailing

    var body: some View {
        HStack(spacing: DS.Space.m) {
            if let symbol {
                Image(systemName: symbol)
                    .font(.body.weight(DS.symbolWeight))
                    .foregroundStyle(accent)
                    .frame(width: 24)
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(DS.Typo.body)
                    .foregroundStyle(dimmed ? DS.Palette.secondary : DS.Palette.primary)
                    .dsLineLimit(2)   // more lines at accessibility text sizes
                if let subtitle {
                    Text(subtitle).font(DS.Typo.caption).foregroundStyle(DS.Palette.secondary).dsLineLimit(2)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            trailing
        }
        .padding(.vertical, DS.Space.s)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }
}

extension LBWrapRow where Trailing == EmptyView {
    init(title: String, subtitle: String? = nil, symbol: String? = nil, accent: Color = DS.Palette.secondary) {
        self.init(title: title, subtitle: subtitle, symbol: symbol, accent: accent) { EmptyView() }
    }
}

/// A short status word under a row's value: stage, "Test", wait time.
struct LBBadge: View {
    let text: String
    var color: Color = DS.Palette.secondary
    var body: some View {
        Text(text).font(DS.Typo.caption).foregroundStyle(color).monospacedDigit().lineLimit(1).fixedSize()
    }
}

/// "Looks like a test" suggestions: mark as test (left out of counts) or wave it off.
struct LBTestSuggestionSection: View {
    private struct Suggestion: Identifiable { var id: String; var name: String }
    @MainActor private var lb: LawnBrosStore { LawnBrosStore.shared }
    @MainActor private var flags: LBLocalLeads { LBLocalLeads.shared }

    var body: some View {
        let s = flags.suggestions(quotes: lb.quotes, leads: lb.leads)
        let rows: [Suggestion] = s.quotes.map { Suggestion(id: LBLeadLogic.id(quote: $0), name: $0.name.nilIfEmpty ?? "Website lead") }
            + s.leads.map { Suggestion(id: LBLeadLogic.id(lead: $0), name: $0.author.nilIfEmpty ?? "Nextdoor lead") }
        if !rows.isEmpty {
            Section {
                ForEach(rows) { r in
                    LBWrapRow(title: r.name, subtitle: "Looks like a test", symbol: "testtube.2", accent: DS.Palette.warning) {
                        Menu {
                            Button("Mark as test", systemImage: "testtube.2") { withAnimation(DS.Motion.quick) { flags.setTest(r.id, true) } }
                            Button("It's a real lead", systemImage: "person.crop.circle.badge.checkmark") { withAnimation(DS.Motion.quick) { flags.setTest(r.id, false) } }
                        } label: { Text("Review").font(DS.Typo.caption) }
                    }
                }
            } header: { SectionHeader(title: "Test leads?") } footer: {
                Text("Test leads stay in the list but aren't counted on Home, in alerts or by the assistant. Saved on this phone only.")
            }
            .listRowBackground(DS.Palette.surface)
        }
    }
}

/// The "Test lead" switch on a lead's sheet.
struct LBTestLeadToggle: View {
    let id: String
    @MainActor private var flags: LBLocalLeads { LBLocalLeads.shared }

    var body: some View {
        Section {
            Toggle(isOn: Binding(get: { flags.testIds.contains(id) }, set: { flags.setTest(id, $0) })) {
                Label("Test lead", systemImage: "testtube.2")
            }
        } footer: { Text("Test leads aren't counted on Home, in alerts or by the assistant. Saved on this phone only.") }
        .listRowBackground(DS.Palette.surface)
    }
}

extension LBLeadStage {
    /// Red stays for problems: only a brand-new lead waiting on you is highlighted.
    var color: Color {
        switch self {
        case .new: return DS.Palette.warning
        case .won: return DS.Palette.positive
        default: return DS.Palette.secondary
        }
    }
}
