// SPDX-License-Identifier: GPL-3.0-or-later

import SwiftUI
import AppKit

/// A clickable card for one way of supporting the app (GitHub Sponsors, Ko-fi).
struct SupportCard: View {
    enum Kind { case sponsors, kofi }
    let kind: Kind
    var compact = false

    @State private var hover = false

    private var url: URL { kind == .sponsors ? Support.sponsorsURL : Support.kofiURL }
    private var title: String { kind == .sponsors ? "GitHub Sponsors" : "Ko-fi" }
    private var subtitle: String {
        kind == .sponsors ? String(localized: "Monthly or one-time") : String(localized: "Buy me a coffee")
    }
    private var colors: [Color] {
        kind == .sponsors
            ? [Color(red: 0.92, green: 0.30, blue: 0.62), Color(red: 0.66, green: 0.16, blue: 0.47)]
            : [Color(red: 0.20, green: 0.70, blue: 0.90), Color(red: 0.09, green: 0.45, blue: 0.76)]
    }

    var body: some View {
        Button { NSWorkspace.shared.open(url) } label: {
            HStack(spacing: compact ? 10 : 12) {
                symbol
                    .frame(width: compact ? 34 : 42, height: compact ? 34 : 42)
                    .background(Circle().fill(.white.opacity(0.18)))
                VStack(alignment: .leading, spacing: 1) {
                    Text(verbatim: title).font(.system(size: compact ? 13 : 14, weight: .semibold))
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                    Text(subtitle).font(.system(size: compact ? 11 : 12)).opacity(0.85)
                        .lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
            }
            .foregroundStyle(.white)
            .padding(.horizontal, compact ? 12 : 14)
            .padding(.vertical, compact ? 9 : 12)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .frame(minHeight: compact ? 52 : 66)
            .background {
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(LinearGradient(colors: colors, startPoint: .topLeading, endPoint: .bottomTrailing))
                    .overlay(alignment: .topTrailing) {
                        // Soft shine in the corner.
                        Circle().fill(.white.opacity(0.12)).frame(width: 90, height: 90).offset(x: 30, y: -40)
                    }
                    .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(.white.opacity(0.18)))
                    .shadow(color: colors[1].opacity(hover ? 0.45 : 0.25), radius: hover ? 8 : 4, y: 2)
            }
            .brightness(hover ? 0.04 : 0)
            .scaleEffect(hover ? 1.015 : 1)
            .animation(.easeOut(duration: 0.15), value: hover)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hover = $0 }
        .help(url.absoluteString)
    }

    @ViewBuilder private var symbol: some View {
        let size: CGFloat = compact ? 16 : 19
        switch kind {
        case .sponsors:
            Image(systemName: "heart.fill").font(.system(size: size, weight: .semibold))
        case .kofi:
            // A cup with a small heart, as on Ko-fi's own buttons.
            ZStack {
                Image(systemName: "cup.and.saucer.fill").font(.system(size: size, weight: .semibold))
                Image(systemName: "heart.fill")
                    .font(.system(size: size * 0.4, weight: .bold))
                    .foregroundStyle(Color(red: 1, green: 0.37, blue: 0.36))
                    .offset(x: -size * 0.08, y: -size * 0.12)
            }
        }
    }
}

/// GitHub Sponsors and Ko-fi side by side.
struct SupportCards: View {
    var compact = false
    var body: some View {
        EqualColumns(spacing: 10) {
            SupportCard(kind: .sponsors, compact: compact)
            SupportCard(kind: .kofi, compact: compact)
        }
    }
}

/// Lays its views out side by side in columns of the same width and height.
struct EqualColumns: Layout {
    var spacing: CGFloat = 10

    private func columnWidth(_ width: CGFloat?, _ count: Int) -> CGFloat? {
        width.map { ($0 - spacing * CGFloat(count - 1)) / CGFloat(count) }
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        guard !subviews.isEmpty else { return .zero }
        let w = columnWidth(proposal.width, subviews.count)
        let sizes = subviews.map { $0.sizeThatFits(ProposedViewSize(width: w, height: nil)) }
        let col = w ?? sizes.map(\.width).max()!
        return CGSize(width: col * CGFloat(subviews.count) + spacing * CGFloat(subviews.count - 1),
                      height: sizes.map(\.height).max()!)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let w = columnWidth(bounds.width, subviews.count)!
        for (i, v) in subviews.enumerated() {
            v.place(at: CGPoint(x: bounds.minX + CGFloat(i) * (w + spacing), y: bounds.minY),
                    proposal: ProposedViewSize(width: w, height: bounds.height))
        }
    }
}

/// Credit to the original 7-Zip, with a link to its site.
struct OriginalCredit: View {
    /// Drawn on its own panel (the prompt); in a Settings section the row is the panel.
    var boxed = true
    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: "star.circle.fill")
                .font(.system(size: 20))
                .foregroundStyle(.yellow, .secondary.opacity(0.35))
            VStack(alignment: .leading, spacing: 4) {
                Text("Credit is also due, perhaps above all, to the original: 7-Zip by Igor Pavlov. Consider thanking its author too.")
                    .font(.callout)
                    .fixedSize(horizontal: false, vertical: true)
                Link(destination: Support.sevenZipURL) {
                    Label { Text(verbatim: "7-zip.org") } icon: { Image(systemName: "arrow.up.right.square") }.font(.callout.weight(.medium))
                }
            }
            Spacer(minLength: 0)
        }
        .padding(boxed ? 12 : 0)
        .background {
            if boxed { RoundedRectangle(cornerRadius: 10, style: .continuous).fill(.quaternary.opacity(0.6)) }
        }
    }
}

/// The one-time support window shown after the app has been used for a while.
struct SupportPromptView: View {
    var onClose: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 14) {
                Image(nsImage: NSApp.applicationIconImage)
                    .resizable()
                    .frame(width: 64, height: 64)
                VStack(alignment: .leading, spacing: 3) {
                    Text("Thanks for using 7-Zip!").font(.title2.weight(.semibold))
                    Text("I see you've been using it for a while now. I hope you like it!")
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }

            VStack(alignment: .leading, spacing: 10) {
                row("lightbulb", Text("Have an idea that keeps the app close to the original 7-Zip (that's the whole point of it), or something else to report? Let me know on [GitHub](https://github.com/marekkijo/7zip-mac/issues)."))
                row("person.2", Text("It's great when you tell your friends about it."))
                row("heart", Text("And if you'd like to show that you appreciate it, a sponsorship would mean a lot."))
            }

            SupportCards()

            OriginalCredit()

            HStack {
                Text("This message is shown only once.").font(.caption).foregroundStyle(.secondary)
                Spacer()
                Button("Close", action: onClose).keyboardShortcut(.defaultAction)
            }
        }
        .padding(22)
        .frame(width: 500)
    }

    private func row(_ symbol: String, _ text: Text) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Image(systemName: symbol).foregroundStyle(.tint).frame(width: 18)
            text.fixedSize(horizontal: false, vertical: true)
        }
    }
}
