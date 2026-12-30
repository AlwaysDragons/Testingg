import SwiftUI
import UIKit

// Lawn Bros → Social tab: what the automated posting tasks reported (through the Forge MCP connector), plus
// posts or ideas logged by hand. Nothing here posts anything; "Open post" only opens the link.

/// The Social tab's sections inside LawnBrosView's List.
struct LBSocialSections: View {
    let query: String
    let accent: Color
    let open: (LBSheet) -> Void
    @Environment(LifeStore.self) private var store
    @State private var platform: LBSocialPlatform?
    @MainActor private var social: LBSocialStore { LBSocialStore.shared }

    var body: some View {
        let posts = social.posts
        let weeks = LBSocialLogic.weeks(posts)
        let this = weeks.this
        let last = weeks.last
        let groups = LBSocialLogic.grouped(posts, platform: platform, query: query)
        let platforms = LBSocialPlatform.allCases.filter { p in posts.contains { $0.platformKind == p } }

        Section {
            if !social.available {
                EmptyState(symbol: "megaphone", title: "Social isn't set up yet",
                           message: "The database update for social posts hasn't been applied. Once it is, your posting tasks can log posts here.")
            } else if posts.isEmpty {
                EmptyState(symbol: "megaphone", title: social.loaded ? "No posts yet" : "Loading posts",
                           message: "Your automated posting tasks fill this in through the Forge connector after each run. Setup: paste the block in LAWNBROS-SOCIAL-MCP.md into each task.",
                           actionTitle: "Log a post or idea", action: { open(.addSocialPost) })
            } else {
                Grid(alignment: .leading, horizontalSpacing: DS.Space.m, verticalSpacing: DS.Space.xs) {
                    GridRow {
                        weekStat("Posts", Double(this.posts), last: Double(last.posts))
                        weekStat("Views", this.views, last: last.views)
                        weekStat("Likes", this.likes, last: last.likes)
                        weekStat("Leads", this.leads, last: last.leads)
                    }
                }
                .padding(.vertical, DS.Space.xs)
                .accessibilityElement(children: .contain)
            }
        } header: {
            if social.available && !posts.isEmpty { SectionHeader(title: "This week") }
        } footer: {
            if let e = social.lastError { Text(e).font(DS.Typo.caption).foregroundStyle(DS.Palette.warning) }
        }
        .listRowBackground(DS.Palette.surface)
        .task { await social.reload(repo: store.repo) }

        if platforms.count > 1 {
            Section {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: DS.Space.s) {
                        chip(nil)
                        ForEach(platforms) { chip($0) }
                    }
                    .padding(.horizontal, DS.Space.xs)
                }
            }
            .listRowBackground(Color.clear)
            .listRowInsets(EdgeInsets(top: 0, leading: DS.Space.xs, bottom: 0, trailing: DS.Space.xs))
        }

        ForEach(groups) { group in
            Section {
                ForEach(group.posts) { p in
                    Button { open(.socialPost(p.id)) } label: { LBSocialRow(post: p, accent: accent) }
                        .buttonStyle(.plain)
                }
            } header: { SectionHeader(title: group.section.rawValue) }
            .listRowBackground(DS.Palette.surface)
        }

        if social.available && !posts.isEmpty {
            Section {
                Button("Log a post or idea", systemImage: "plus") { open(.addSocialPost) }
            }
            .listRowBackground(DS.Palette.surface)
        }
    }

    private func weekStat(_ label: String, _ value: Double?, last: Double?) -> some View {
        let change = LBSocialLogic.change(value, last: last)
        return VStack(alignment: .leading, spacing: 2) {
            Text(LBSocialLogic.formatCount(value)).font(DS.Typo.number).lineLimit(1).minimumScaleFactor(0.7)
            Text(label).font(DS.Typo.caption)
            HStack(spacing: 4) {
                Text("Last wk " + LBSocialLogic.formatCount(last)).foregroundStyle(DS.Palette.secondary)
                if let change, change != "Same" {
                    Text(change).foregroundStyle(change.hasPrefix("\u{2212}") ? DS.Palette.warning : accent)
                }
            }
            .font(DS.Typo.micro).lineLimit(1).minimumScaleFactor(0.8)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(LBSocialLogic.statAccessibility(label, value, last: last))
    }

    private func chip(_ p: LBSocialPlatform?) -> some View {
        let on = platform == p
        return Button { withAnimation(DS.Motion.quick) { platform = p } } label: {
            DSChip(p?.name ?? "All", symbol: p?.symbol, color: on ? accent : DS.Palette.secondary, style: on ? .solid : .tinted)
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(on ? .isSelected : [])
    }
}

/// One post: platform symbol, headline, when, key numbers, status pill.
struct LBSocialRow: View {
    let post: LBSocialPost
    let accent: Color

    var body: some View {
        HStack(spacing: DS.Space.m) {
            Image(systemName: post.platformKind.symbol)
                .font(.body.weight(DS.symbolWeight))
                .foregroundStyle(accent)
                .frame(width: 24)
                .accessibilityLabel(post.platformKind.name)
            VStack(alignment: .leading, spacing: 2) {
                Text(post.headline).font(DS.Typo.body).foregroundStyle(DS.Palette.primary).dsLineLimit(2)
                Text([post.platformKind.name, LBSocialFormat.when(post), LBSocialLogic.metricsLine(post)].compactMap { $0 }.joined(separator: " · "))
                    .font(DS.Typo.caption).foregroundStyle(DS.Palette.secondary).dsLineLimit(1)
            }
            Spacer(minLength: DS.Space.s)
            if post.hasPicture { LBSocialPicture(post: post, size: 44) }   // the picture that went with it
            DSChip(post.statusKind.label, color: LBSocialFormat.color(post.statusKind, accent: accent))
        }
        .padding(.vertical, DS.Space.s)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }
}

enum LBSocialFormat {
    /// "Sat, Dec 27, 8:00 AM" for when it went out or will.
    static func when(_ p: LBSocialPost) -> String? {
        let d: Date?
        switch p.statusKind {
        case .scheduled: d = p.scheduledFor
        case .posted: d = p.postedAt
        default: d = nil
        }
        return d?.formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day().hour().minute())
    }

    static func color(_ s: LBSocialStatus, accent: Color) -> Color {
        switch s {
        case .posted: return DS.Palette.positive
        case .scheduled: return accent
        case .failed: return DS.Palette.critical
        case .idea, .draft: return DS.Palette.secondary
        }
    }
}

// MARK: - Detail

struct LBSocialPostSheet: View {
    let postId: UUID
    let accent: Color
    @State private var notes = ""
    @State private var loadedNotes = false
    @State private var confirmDelete = false
    @State private var copied = false
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL
    @MainActor private var social: LBSocialStore { LBSocialStore.shared }

    var body: some View {
        NavigationStack {
            if let p = social.posts.first(where: { $0.id == postId }) {
                List {
                    Section {
                        VStack(alignment: .leading, spacing: DS.Space.xs) {
                            Label(p.platformKind.name, systemImage: p.platformKind.symbol)
                                .font(DS.Typo.caption).foregroundStyle(DS.Palette.secondary)
                            Text(p.headline).font(DS.Typo.title).dsLineLimit(3)
                            if let w = LBSocialFormat.when(p) {
                                Text((p.statusKind == .scheduled ? "Scheduled for " : "Posted ") + w)
                                    .font(DS.Typo.caption).foregroundStyle(DS.Palette.secondary)
                            }
                        }
                        Picker("Status", selection: Binding(get: { p.statusKind }, set: { s in Task { _ = await social.update(p, status: s, notes: notes) } })) {
                            ForEach(LBSocialStatus.allCases) { Text($0.label).tag($0) }
                        }
                    }
                    .listRowBackground(DS.Palette.surface)

                    if let caption = p.caption, !caption.isEmpty {
                        Section {
                            Text(caption).font(DS.Typo.body).textSelection(.enabled)
                            Button(copied ? "Copied" : "Copy caption", systemImage: copied ? "checkmark" : "doc.on.doc") {
                                UIPasteboard.general.string = caption
                                copied = true
                            }
                        } header: { SectionHeader(title: "Caption") }
                        .listRowBackground(DS.Palette.surface)
                    }

                    if !(p.photoIds ?? []).isEmpty || p.picture != nil || !(p.imageNote ?? "").isEmpty {
                        Section {
                            if !(p.photoIds ?? []).isEmpty || p.picture != nil {
                                ScrollView(.horizontal, showsIndicators: false) {
                                    HStack(spacing: DS.Space.s) {
                                        ForEach(p.photoIds ?? [], id: \.self) { id in LBSocialPicture(post: p, photoId: id, size: 160) }
                                        if (p.photoIds ?? []).isEmpty { LBSocialPicture(post: p, size: 160) }
                                    }
                                }
                            }
                            if let n = p.imageNote, !n.isEmpty { Text(n).font(DS.Typo.caption).foregroundStyle(DS.Palette.secondary) }
                        } header: { SectionHeader(title: "Picture") }
                        .listRowBackground(DS.Palette.surface)
                    }

                    if !p.media.isEmpty {
                        Section {
                            ScrollView(.horizontal, showsIndicators: false) {
                                HStack(spacing: DS.Space.s) {
                                    ForEach(p.media, id: \.self) { url in
                                        AsyncImage(url: url) { phase in
                                            if let image = phase.image {
                                                image.resizable().scaledToFill()
                                            } else {
                                                Image(systemName: "photo").foregroundStyle(DS.Palette.secondary)
                                            }
                                        }
                                        .frame(width: 120, height: 120)
                                        .background(DS.Palette.raised)
                                        .clipShape(RoundedRectangle(cornerRadius: DS.Radius.control, style: .continuous))
                                        .accessibilityLabel("Post media")
                                    }
                                }
                            }
                        } header: { SectionHeader(title: "Media") }
                        .listRowBackground(DS.Palette.surface)
                    }

                    let metrics = LBSocialLogic.allMetrics(p)
                    Section {
                        if metrics.isEmpty {
                            Text("No numbers reported yet.").font(DS.Typo.body).foregroundStyle(DS.Palette.secondary)
                        }
                        ForEach(metrics, id: \.name) { m in
                            ListRow(title: m.name) { RowValue(text: m.value) }
                        }
                    } header: { SectionHeader(title: "Numbers") } footer: {
                        if let at = p.metricsUpdatedAt { Text("Updated " + LBSocialLogic.ago(at)).font(DS.Typo.caption) }
                    }
                    .listRowBackground(DS.Palette.surface)

                    Section {
                        LBInfoRow(label: "Made by", value: p.taskName ?? "")
                        LBInfoRow(label: "Campaign", value: p.campaign ?? "")
                        TextField("Notes", text: $notes, axis: .vertical).lineLimit(2...6)
                        if notes.trimmingCharacters(in: .whitespacesAndNewlines) != (p.notes ?? "") {
                            Button("Save notes") { Task { _ = await social.update(p, status: p.statusKind, notes: notes) } }
                        }
                    }
                    .listRowBackground(DS.Palette.surface)

                    Section {
                        if let link = p.link {
                            Button("Open post", systemImage: "arrow.up.right.square") { openURL(link) }
                        }
                        Button("Delete from Forge", role: .destructive) { confirmDelete = true }
                    } footer: { Text("Deleting removes Forge's record only, not the post itself.") }
                    .listRowBackground(DS.Palette.surface)
                }
                .lbSheet("Post")
                .onAppear {
                    guard !loadedNotes else { return }
                    loadedNotes = true
                    notes = p.notes ?? ""
                }
                .confirmationDialog("Delete this post from Forge? The post itself stays on \(p.platformKind.name).", isPresented: $confirmDelete, titleVisibility: .visible) {
                    Button("Delete", role: .destructive) { Task { if await social.delete(p) { dismiss() } } }
                }
            } else {
                EmptyState(symbol: "megaphone", title: "Post not found", message: "It may have been deleted on another device.").lbSheet("Post")
            }
        }
    }
}

// MARK: - Log a post or idea

/// A starting point for "Log a post": a finished job's title, caption and photos (LBJourney).
struct LBSocialPrefill: Hashable, Identifiable {
    var title: String
    var caption: String
    var photoIds: [UUID]
    var id: String { title + caption + photoIds.map(\.uuidString).joined() }
}

struct LBSocialAddSheet: View {
    var prefill: LBSocialPrefill? = nil
    @Environment(\.dismiss) private var dismiss
    @State private var filled = false
    @State private var platform: LBSocialPlatform = .facebook
    @State private var status: LBSocialStatus = .idea
    @State private var title = ""
    @State private var caption = ""
    @State private var url = ""
    @State private var when = Date().addingTimeInterval(86_400)
    @State private var notes = ""
    @State private var saving = false
    @MainActor private var social: LBSocialStore { LBSocialStore.shared }

    private var canSave: Bool {
        !saving && !(title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && caption.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Picker("Platform", selection: $platform) {
                        ForEach(LBSocialPlatform.allCases) { Label($0.name, systemImage: $0.symbol).tag($0) }
                    }
                    Picker("Status", selection: $status) {
                        ForEach(LBSocialStatus.allCases) { Text($0.label).tag($0) }
                    }
                    if status == .scheduled { DatePicker("Goes out", selection: $when) }
                }
                Section {
                    TextField("Title or topic", text: $title)
                    TextField("Caption", text: $caption, axis: .vertical).lineLimit(3...10)
                    TextField("Link to the post", text: $url).keyboardType(.URL).textInputAutocapitalization(.never).autocorrectionDisabled()
                    TextField("Notes", text: $notes, axis: .vertical).lineLimit(1...4)
                } footer: {
                    if let n = prefill?.photoIds.count, n > 0 {
                        Text("\(n) job photo\(n == 1 ? "" : "s") attached for your posting task. This only records it in Forge. Nothing is posted.")
                    } else {
                        Text("This only records it in Forge. Nothing is posted.")
                    }
                }
            }
            .scrollContentBackground(.hidden)
            .dsScreen()
            .navigationTitle("Log a post")
            .onAppear {
                guard !filled, let p = prefill else { return }
                filled = true
                title = p.title; caption = p.caption
            }
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        saving = true
                        Task {
                            let ok = await social.add(platform: platform, status: status, title: title, caption: caption, postUrl: url,
                                                      scheduledFor: status == .scheduled ? when : nil, notes: notes,
                                                      photoIds: prefill?.photoIds ?? [])
                            saving = false
                            if ok { dismiss() }
                        }
                    }
                    .disabled(!canSave)
                }
            }
        }
    }
}

// MARK: - Today row

/// One line on Lawn Bros → Today when posts exist: this week's count and what's scheduled. Opens the Social tab.
struct LBSocialTodayRow: View {
    @Binding var tab: LBTab
    @MainActor private var social: LBSocialStore { LBSocialStore.shared }

    // Posts load when the app connects (LifeRootView) and stay fresh by realtime, so no load here.
    var body: some View {
        let posts = social.posts
        Group {
            if !posts.isEmpty {
                let w = LBSocialLogic.weeks(posts).this
                let scheduled = posts.filter { $0.statusKind == .scheduled && ($0.scheduledFor ?? .distantPast) >= Date() }.count
                Section {
                    Button { withAnimation(DS.Motion.quick) { tab = .social } } label: {
                        ListRow(title: "Social: " + SiriSpeech.count(w.posts, "post") + " this week",
                                subtitle: scheduled > 0 ? Optional("\(scheduled) scheduled") : (w.views.map { LBSocialLogic.formatCount($0) + " views" }),
                                symbol: "megaphone", accent: DS.Palette.secondary) {
                            Image(systemName: "chevron.right").font(DS.Typo.caption).foregroundStyle(DS.Palette.tertiary)
                        }
                    }
                    .buttonStyle(.plain)
                }
                .listRowBackground(DS.Palette.surface)
            }
        }
    }
}

/// A post's picture: one of your job photos (signed link, made when shown), else the image link the task logged,
/// else its first media link. A plain placeholder when it can't load.
struct LBSocialPicture: View {
    let post: LBSocialPost
    var photoId: UUID? = nil
    var size: CGFloat = 44
    @State private var url: URL?
    @State private var resolved = false
    @MainActor private var photos: LBJobPhotoStore { LBJobPhotoStore.shared }

    var body: some View {
        ZStack {
            DS.Palette.raised
            if let url {
                AsyncImage(url: url) { phase in
                    if let image = phase.image { image.resizable().scaledToFill() } else if phase.error != nil { placeholder } else { ProgressView() }
                }
            } else if resolved {
                placeholder
            }
        }
        .frame(width: size, height: size)
        .clipShape(RoundedRectangle(cornerRadius: DS.Radius.control, style: .continuous))
        .accessibilityLabel(post.imageNote.map { "Picture: " + $0 } ?? "Post picture")
        .task(id: (photoId ?? post.photoIds?.first)?.uuidString ?? post.imageUrl ?? "") { await resolve() }
    }

    private var placeholder: some View {
        Image(systemName: "photo").foregroundStyle(DS.Palette.secondary)
    }

    private func resolve() async {
        if let id = photoId ?? post.photoIds?.first, let row = photos.photo(id), let u = await photos.url(for: LBPhotoItem(row)) {
            url = u
        } else {
            url = post.picture ?? post.media.first
        }
        resolved = true
    }
}
