import SwiftUI

// Pilot for the widget remake in Google's Material 3 Expressive look
// (docs/design/WIDGET-DESIGN.md): Gmail in three structures plus a hero card,
// each a variant of the same widget. Snapshot-only for now.

private extension MailMessage {
    /// A steady index per sender, so a person keeps their color and shape.
    var hue: Int {
        var h: UInt32 = 2_166_136_261  // FNV-1a spreads short names well
        for u in senderName.unicodeScalars { h = (h ^ u.value) &* 16_777_619 }
        return Int(h % 997)
    }
    var initial: String { senderName.first.map { String($0).uppercased() } ?? "?" }
}

private enum M3Type {
    static func title(_ size: CGFloat = 16) -> Font { .system(size: size, weight: .semibold, design: .rounded) }
    static func body(_ size: CGFloat = 13, _ weight: Font.Weight = .regular) -> Font { .system(size: size, weight: weight, design: .rounded) }
    static func display(_ size: CGFloat) -> Font { .system(size: size, weight: .medium, design: .rounded).monospacedDigit() }
}

/// The card: a tonal container with Material's large corners, no outline.
struct M3Card<Content: View>: View {
    let scheme: MaterialScheme
    var fill: Color?
    @ViewBuilder var content: Content

    var body: some View {
        content
            .padding(16)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .background(RoundedRectangle(cornerRadius: 28, style: .continuous).fill(fill ?? scheme.surfaceContainer))
    }
}

/// A sender's initial in their own color and shape.
private struct ShapeAvatar: View {
    let message: MailMessage
    let scheme: MaterialScheme
    var size: CGFloat = 28
    var inverted = false

    private static let kinds: [ExpressiveShape.Kind] = [.cookie9, .circle, .cookie6, .squircle, .cookie4]

    var body: some View {
        let family = scheme.family(message.hue)
        Text(message.initial)
            .font(.system(size: size * 0.42, weight: .bold, design: .rounded))
            .foregroundStyle(inverted ? family.container : family.on)
            .frame(width: size, height: size)
            .background(ExpressiveShape(kind: Self.kinds[message.hue % Self.kinds.count]).fill(inverted ? family.on : family.container))
    }
}

/// "Gmail" with its envelope in a cookie, and an optional filled count chip.
private struct M3Header: View {
    let scheme: MaterialScheme
    var count: Int?

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "envelope.fill")
                .font(.system(size: 12, weight: .bold))
                .foregroundStyle(scheme.onPrimaryContainer)
                .frame(width: 28, height: 28)
                .background(ExpressiveShape(kind: .cookie9).fill(scheme.primaryContainer))
            Text("Gmail").font(M3Type.title()).foregroundStyle(scheme.onSurface)
            Spacer()
            if let count {
                Text("\(count) new")
                    .font(M3Type.body(12, .bold))
                    .foregroundStyle(scheme.onPrimary)
                    .padding(.horizontal, 10).padding(.vertical, 5)
                    .background(Capsule().fill(scheme.primary))
            }
        }
    }
}

// MARK: - A: sender tiles

struct MailPilotTiles: View {
    let scheme: MaterialScheme
    let mail: MailSnapshot
    let large: Bool
    var now = Date()

    var body: some View {
        M3Card(scheme: scheme) {
            VStack(alignment: .leading, spacing: 10) {
                M3Header(scheme: scheme, count: mail.unread)
                let shown = Array(mail.messages.prefix(large ? 4 : 2))
                Grid(horizontalSpacing: 6, verticalSpacing: 6) {
                    ForEach(0..<(shown.count + 1) / 2, id: \.self) { r in
                        GridRow {
                            ForEach(r * 2..<min(r * 2 + 2, shown.count), id: \.self) { i in
                                tile(shown[i], corner: corners(i, count: shown.count))
                            }
                        }
                    }
                }
                if large {
                    Spacer(minLength: 0)
                    HStack(spacing: 6) {
                        HStack(spacing: -6) {
                            ForEach(mail.messages.dropFirst(4).prefix(3)) { ShapeAvatar(message: $0, scheme: scheme, size: 24) }
                        }
                        Text("+\(max(0, mail.unread - 4)) more").font(M3Type.body(12, .medium)).foregroundStyle(scheme.onSurfaceVariant)
                        Spacer()
                        Label("Open", systemImage: "arrow.up.right")
                            .font(M3Type.body(13, .semibold)).foregroundStyle(scheme.onPrimaryContainer)
                            .padding(.horizontal, 14).padding(.vertical, 8)
                            .background(Capsule().fill(scheme.primaryContainer))
                    }
                }
            }
        }
    }

    /// Big outer corners, small inner ones: the tiles read as one connected group.
    private func corners(_ i: Int, count: Int) -> RectangleCornerRadii {
        let big: CGFloat = 20, small: CGFloat = 6
        let left = i % 2 == 0, top = i < 2, bottom = i >= count - 2
        return RectangleCornerRadii(topLeading: left && top ? big : small, bottomLeading: left && bottom ? big : small,
                                    bottomTrailing: !left && bottom ? big : small, topTrailing: !left && top ? big : small)
    }

    private func tile(_ m: MailMessage, corner: RectangleCornerRadii) -> some View {
        let family = scheme.family(m.hue)
        return VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                ShapeAvatar(message: m, scheme: scheme, size: 26, inverted: true)
                Spacer(minLength: 0)
                Text(MailRead.age(m.received, now: now)).font(M3Type.body(11, .semibold)).foregroundStyle(family.on.opacity(0.75))
            }
            Text(m.senderName).font(M3Type.body(13, .bold)).foregroundStyle(family.on).lineLimit(1)
            Text(m.subject).font(M3Type.body(12)).foregroundStyle(family.on.opacity(0.8)).lineLimit(2)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(10)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(UnevenRoundedRectangle(cornerRadii: corner, style: .continuous).fill(family.container))
    }
}

// MARK: - B: big count in a cookie

struct MailPilotCount: View {
    let scheme: MaterialScheme
    let mail: MailSnapshot
    let large: Bool
    var now = Date()

    var body: some View {
        M3Card(scheme: scheme) {
            if large {
                VStack(alignment: .leading, spacing: 12) {
                    M3Header(scheme: scheme)
                    HStack(spacing: 14) {
                        countBadge(132)
                        VStack(alignment: .leading, spacing: 2) {
                            Text("unread").font(M3Type.body(15, .semibold)).foregroundStyle(scheme.onSurface)
                            Text("Newest from \(mail.messages.first?.senderName ?? "")").font(M3Type.body(12)).foregroundStyle(scheme.onSurfaceVariant)
                                .lineLimit(2)
                        }
                    }
                    Spacer(minLength: 0)
                    ForEach(mail.messages.prefix(2)) { card($0) }
                }
            } else {
                HStack(spacing: 14) {
                    countBadge(120)
                    VStack(alignment: .leading, spacing: 8) {
                        M3Header(scheme: scheme)
                        Spacer(minLength: 0)
                        if let m = mail.messages.first { card(m) }
                    }
                }
            }
        }
    }

    private func countBadge(_ size: CGFloat) -> some View {
        Text("\(mail.unread)")
            .font(M3Type.display(size * 0.4))
            .foregroundStyle(scheme.onPrimaryContainer)
            .frame(width: size, height: size)
            .background(ExpressiveShape(kind: .cookie9).fill(scheme.primaryContainer))
    }

    private func card(_ m: MailMessage) -> some View {
        HStack(spacing: 10) {
            ShapeAvatar(message: m, scheme: scheme, size: 30)
            VStack(alignment: .leading, spacing: 1) {
                Text(m.senderName).font(M3Type.body(13, .bold)).foregroundStyle(scheme.onSurface).lineLimit(1)
                Text(m.subject).font(M3Type.body(12)).foregroundStyle(scheme.onSurfaceVariant).lineLimit(1)
            }
            Spacer(minLength: 0)
            Text(MailRead.age(m.received, now: now)).font(M3Type.body(11, .semibold)).foregroundStyle(scheme.primary)
        }
        .padding(10)
        .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(scheme.surfaceContainerHighest))
    }
}

// MARK: - C: connected list

struct MailPilotList: View {
    let scheme: MaterialScheme
    let mail: MailSnapshot
    let large: Bool
    var now = Date()

    var body: some View {
        let shown = Array(mail.messages.prefix(large ? 6 : 2))
        M3Card(scheme: scheme) {
            VStack(alignment: .leading, spacing: 10) {
                M3Header(scheme: scheme, count: mail.unread)
                VStack(spacing: 2) {
                    ForEach(Array(shown.enumerated()), id: \.element.id) { i, m in
                        row(m, first: i == 0, last: i == shown.count - 1)
                    }
                }
            }
        }
    }

    private func row(_ m: MailMessage, first: Bool, last: Bool) -> some View {
        let big: CGFloat = 18, small: CGFloat = 4
        return HStack(spacing: 10) {
            ShapeAvatar(message: m, scheme: scheme, size: 26)
            Text(m.senderName).font(M3Type.body(13, .bold)).foregroundStyle(scheme.onSurface).lineLimit(1)
            Text(m.subject).font(M3Type.body(12)).foregroundStyle(scheme.onSurfaceVariant).lineLimit(1)
            Spacer(minLength: 0)
            Text(MailRead.age(m.received, now: now)).font(M3Type.body(11, .semibold)).foregroundStyle(scheme.primary)
        }
        .padding(.horizontal, 10).padding(.vertical, 8)
        .background(UnevenRoundedRectangle(cornerRadii: RectangleCornerRadii(
            topLeading: first ? big : small, bottomLeading: last ? big : small,
            bottomTrailing: last ? big : small, topTrailing: first ? big : small), style: .continuous)
            .fill(scheme.surfaceContainerHighest))
    }
}

// MARK: - Hero: the one full-color card

struct MailPilotHero: View {
    let scheme: MaterialScheme
    let mail: MailSnapshot

    var body: some View {
        M3Card(scheme: scheme, fill: scheme.primary) {
            VStack(alignment: .leading, spacing: 0) {
                HStack {
                    Image(systemName: "envelope.fill").font(.system(size: 14, weight: .bold))
                    Text("Gmail").font(M3Type.title(15))
                    Spacer(minLength: 0)
                    HStack(spacing: -7) {
                        ForEach(mail.messages.prefix(3)) { ShapeAvatar(message: $0, scheme: scheme, size: 22) }
                    }
                }
                .foregroundStyle(scheme.onPrimary)
                Spacer(minLength: 0)
                HStack(alignment: .bottom) {
                    Text("\(mail.unread)")
                        .font(M3Type.display(30))
                        .foregroundStyle(scheme.onPrimaryContainer)
                        .frame(width: 78, height: 78)
                        .background(ExpressiveShape(kind: .sunny).fill(scheme.primaryContainer))
                    Spacer(minLength: 0)
                    Text("new").font(M3Type.body(13, .semibold)).foregroundStyle(scheme.onPrimary.opacity(0.85))
                }
            }
        }
    }
}

/// The comparison sheet: each structure in medium and large, with colors from two different seeds.
struct MailPilotSheet: View {
    var now = Date()

    private let medium = CGSize(width: 352, height: 168)
    private let large = CGSize(width: 352, height: 352)
    private let small = CGSize(width: 168, height: 168)

    var body: some View {
        let mail = MailSnapshot.sample(now: now)
        let rows: [(String, MaterialScheme, [MaterialScheme])] = [
            ("Light · seed from a blue wallpaper", MaterialScheme(seed: Color(hex: "#4285F4")!, dark: false),
             [MaterialScheme(seed: Color(hex: "#E8710A")!, dark: false), MaterialScheme(seed: Color(hex: "#9334E6")!, dark: false)]),
            ("Dark · seed from a green wallpaper", MaterialScheme(seed: Color(hex: "#1E8E3E")!, dark: true),
             [MaterialScheme(seed: Color(hex: "#D93025")!, dark: true), MaterialScheme(seed: Color(hex: "#12B5CB")!, dark: true)]),
        ]
        VStack(spacing: 0) {
            ForEach(rows, id: \.0) { title, scheme, others in
                VStack(alignment: .leading, spacing: 14) {
                    Text(title).font(M3Type.title(20)).foregroundStyle(scheme.onSurface)
                    HStack(alignment: .top, spacing: 24) {
                        labeled("A · Sender tiles", scheme) {
                            MailPilotTiles(scheme: scheme, mail: mail, large: false, now: now).frame(width: medium.width, height: medium.height)
                            MailPilotTiles(scheme: scheme, mail: mail, large: true, now: now).frame(width: large.width, height: large.height)
                        }
                        labeled("B · Big count", scheme) {
                            MailPilotCount(scheme: scheme, mail: mail, large: false, now: now).frame(width: medium.width, height: medium.height)
                            MailPilotCount(scheme: scheme, mail: mail, large: true, now: now).frame(width: large.width, height: large.height)
                        }
                        labeled("C · Connected list", scheme) {
                            MailPilotList(scheme: scheme, mail: mail, large: false, now: now).frame(width: medium.width, height: medium.height)
                            MailPilotList(scheme: scheme, mail: mail, large: true, now: now).frame(width: large.width, height: large.height)
                        }
                        labeled("Hero · other wallpapers", scheme) {
                            MailPilotHero(scheme: scheme, mail: mail).frame(width: small.width, height: small.height)
                            ForEach(Array(others.enumerated()), id: \.offset) { _, other in
                                MailPilotHero(scheme: other, mail: mail).frame(width: small.width, height: small.height)
                            }
                        }
                    }
                }
                .padding(32)
                .frame(maxWidth: .infinity, alignment: .topLeading)
                .background(scheme.surface)
            }
        }
    }

    private func labeled<C: View>(_ title: String, _ scheme: MaterialScheme, @ViewBuilder _ content: () -> C) -> AnyView {
        AnyView(VStack(alignment: .leading, spacing: 12) {
            Text(title).font(M3Type.body(13, .semibold)).foregroundStyle(scheme.onSurfaceVariant)
            AnyView(content())
        })
    }
}
