import SwiftUI
import UIKit

// Lawn Bros → lead / customer → "Quote photos" and "Get AI quote". The camera is the job-photo camera in quote
// mode (up to 15 photos and a short video). The AI quote is a draft: "Use this quote" opens the existing quote
// builder with the price and message filled in, and the builder's Text button opens Messages for the user to send
// (it also marks the lead Quoted with the price, the existing path). Nothing is ever sent from here.

struct LBQuotePhotosSection: View {
    let subject: LBQuoteSubjectInfo
    let accent: Color
    @Environment(CloudSync.self) private var cloud
    @State private var camera: LBCameraMode?
    @State private var viewing: LBPhotoItem?
    @State private var asking = false
    @State private var error: String?
    @State private var result: LBAIQuoteResultBox?
    @MainActor private var photos: LBJobPhotoStore { LBJobPhotoStore.shared }

    var body: some View {
        let items = photos.items(for: subject.photoSubject)
        let photoCount = items.filter { $0.kind == .quote }.count
        let videos = items.filter { $0.kind == .quoteVideo }.count
        Section {
            VStack(alignment: .leading, spacing: DS.Space.s) {
                if !items.isEmpty {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: DS.Space.s) {
                            ForEach(items) { item in
                                Button { viewing = item } label: { LBPhotoThumb(item: item, size: 72) }.buttonStyle(.plain)
                            }
                        }
                    }
                    Text([photoCount > 0 ? "\(photoCount) photo\(photoCount == 1 ? "" : "s")" : nil, videos > 0 ? "\(videos) video\(videos == 1 ? "" : "s")" : nil]
                        .compactMap { $0 }.joined(separator: " · "))
                        .font(DS.Typo.caption).foregroundStyle(DS.Palette.secondary)
                }
                HStack(spacing: DS.Space.s) {
                    Button { camera = .quote(subject) } label: {
                        Label("Quote photos", systemImage: "camera").frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.bordered)
                    Button { getQuote() } label: {
                        Group {
                            if asking { ProgressView() } else { Label("Get AI quote", systemImage: "sparkles") }
                        }
                        .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(items.isEmpty || asking)
                    .accessibilityHint(items.isEmpty ? "Take quote photos first" : "Prices the job from the photos. Nothing is sent.")
                }
                .controlSize(.large)
                .tint(accent)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
                if asking {
                    Text("Looking at the photos and pricing it…").font(DS.Typo.caption).foregroundStyle(DS.Palette.secondary)
                }
                if let error { Text(error).font(DS.Typo.caption).foregroundStyle(DS.Palette.critical) }
            }
            .padding(.vertical, DS.Space.xs)
            .fullScreenCover(item: $camera) { LBJobCameraFlow(mode: $0) }
            .sheet(item: $viewing) { LBPhotoViewer(item: $0) }
            .sheet(item: $result) { box in
                LBAIQuoteSheet(subject: subject, quote: box.quote, accent: accent, retry: { result = nil; getQuote() }).tint(accent)
            }
        } header: { SectionHeader(title: "Quote from photos") } footer: {
            Text("Up to \(LBJobPhotoLogic.maxQuotePhotos) photos and a video of up to a minute. They save to your phone too.")
        }
        .listRowBackground(DS.Palette.surface)
    }

    private func getQuote() {
        guard !asking else { return }
        asking = true
        error = nil
        Task {
            do {
                let q = try await LBAIQuoteService.quote(for: subject, store: photos, supabase: cloud.supabase)
                DS.Haptics.success()
                result = LBAIQuoteResultBox(quote: q)
            } catch {
                DS.Haptics.warning()
                self.error = LBAIQuoteService.friendly(error)
            }
            asking = false
        }
    }
}

/// Identifiable wrapper so a quote result can be a `sheet(item:)`.
struct LBAIQuoteResultBox: Identifiable {
    let id = UUID()
    let quote: LBAIQuote
}

/// The AI's quote: price and message first, the breakdown below. "Use this quote" opens the quote builder.
struct LBAIQuoteSheet: View {
    let subject: LBQuoteSubjectInfo
    let quote: LBAIQuote
    let accent: Color
    let retry: () -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var using = false
    @State private var copied = false

    var body: some View {
        NavigationStack {
            List {
                Section {
                    VStack(alignment: .leading, spacing: DS.Space.xs) {
                        Text(LBAIQuoteLogic.priceText(quote)).font(DS.Typo.hero).lineLimit(1).minimumScaleFactor(0.6)
                        Text(quote.serviceSummary).font(DS.Typo.body)
                        if quote.declined {
                            Text("Not something Lawn Bros does.").font(DS.Typo.caption).foregroundStyle(DS.Palette.warning)
                        } else if quote.needsInfo {
                            Text("Needs one answer first.").font(DS.Typo.caption).foregroundStyle(DS.Palette.warning)
                        }
                    }
                    .padding(.vertical, DS.Space.xs)
                    .accessibilityElement(children: .combine)
                    if let q = quote.question, !q.isEmpty {
                        LBInfoRow(label: "Ask", value: q)
                    }
                }
                .listRowBackground(DS.Palette.surface)

                Section {
                    Text(LBAIQuoteLogic.message(quote)).font(DS.Typo.body).textSelection(.enabled)
                    if LBAIQuoteLogic.hasPlaceholders(quote.message) {
                        Text("Swap [day 1] / [day 2] for days you're free before sending.").font(DS.Typo.caption).foregroundStyle(DS.Palette.secondary)
                    }
                    Button(copied ? "Copied" : "Copy message", systemImage: copied ? "checkmark" : "doc.on.doc") {
                        UIPasteboard.general.string = LBAIQuoteLogic.message(quote)
                        copied = true
                    }
                } header: { SectionHeader(title: "Message") }
                .listRowBackground(DS.Palette.surface)

                if !quote.flags.isEmpty {
                    Section {
                        ForEach(quote.flags, id: \.self) { f in Label(f, systemImage: "exclamationmark.triangle").font(DS.Typo.body) }
                    } header: { SectionHeader(title: "Check first") }
                    .listRowBackground(DS.Palette.surface)
                }

                Section {
                    ForEach(Array(quote.lines.enumerated()), id: \.offset) { _, l in
                        ListRow(title: l.service, subtitle: [l.qty, l.rate].filter { !$0.isEmpty }.joined(separator: " · ").nilIfEmpty) {
                            RowValue(text: LawnBrosLogic.quoteMoney(l.amount))
                        }
                    }
                    ForEach(quote.modifiers, id: \.self) { Text($0).font(DS.Typo.caption).foregroundStyle(DS.Palette.secondary) }
                    if !quote.profitCheck.isEmpty { LBInfoRow(label: "Profit check", value: quote.profitCheck) }
                } header: { SectionHeader(title: "Breakdown") }
                .listRowBackground(DS.Palette.surface)

                if !quote.assumptions.isEmpty {
                    Section {
                        ForEach(quote.assumptions, id: \.self) { Text($0).font(DS.Typo.body) }
                    } header: { SectionHeader(title: "Assumed from the photos") } footer: {
                        Text("If any of these are off, change the price in the next step.")
                    }
                    .listRowBackground(DS.Palette.surface)
                }

                Section {
                    if quote.isQuote {
                        Button("Use this quote") { using = true }
                            .buttonStyle(PrimaryButtonStyle(accent: accent))
                            .listRowInsets(EdgeInsets(top: DS.Space.s, leading: DS.Space.m, bottom: DS.Space.s, trailing: DS.Space.m))
                    }
                    Button("Try again", systemImage: "arrow.clockwise") { dismiss(); retry() }
                } footer: {
                    Text("An AI estimate from your photos. Use this quote opens the quote message: check it, then you send it from Messages.")
                }
                .listRowBackground(DS.Palette.surface)
            }
            .scrollContentBackground(.hidden)
            .dsScreen()
            .navigationTitle("AI quote")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Close") { dismiss() } } }
            .sheet(isPresented: $using) {
                LBQuoteBuilder(customer: subject.quoteCustomer, accent: accent,
                               prefill: LBQuotePrefill(lines: LBAIQuoteLogic.lines(quote), message: LBAIQuoteLogic.message(quote), recentKind: subject.recentKind, recentKey: subject.ref))
                    .tint(accent)
            }
        }
    }
}
