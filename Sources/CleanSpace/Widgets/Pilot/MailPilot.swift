import SwiftUI

// Pilot for the widget remake (docs/design/WIDGET-DESIGN.md): three structures
// for Gmail, each drawn in two skins. Snapshot-only for now; nothing on the desktop uses it.

/// One skin: the surface, text and pastel tiles a style gives every widget.
struct PilotSkin {
    var name: String
    var canvas: Color
    var card: Color
    var border: Color
    var text: Color
    var secondary: Color
    var accent: Color
    var onAccent: Color
    /// Pastel tile fills and their matching strong color (icons, dots), by category.
    var tiles: [Color]
    var inks: [Color]

    func tile(_ i: Int) -> Color { tiles[abs(i) % tiles.count] }
    func ink(_ i: Int) -> Color { inks[abs(i) % inks.count] }

    static func hex(_ s: String) -> Color { Color(hex: s)! }

    static let paper = PilotSkin(
        name: "Paper", canvas: hex("#F1ECE3"), card: hex("#FBF8F2"), border: hex("#E4DCCF"),
        text: hex("#2A2622"), secondary: hex("#8A8177"), accent: hex("#D97757"), onAccent: .white,
        tiles: ["#F7DCCD", "#DCE8D5", "#E5DEF4", "#F6E8BC", "#D9E7F4", "#F4D6DC"].map(hex),
        inks: ["#C8643F", "#5E8A52", "#7A66C2", "#B08A1E", "#3D7DB8", "#C2546E"].map(hex))

    static let dark = PilotSkin(
        name: "Dark", canvas: hex("#141210"), card: hex("#221F1C"), border: hex("#35302A"),
        text: hex("#F1ECE5"), secondary: hex("#9C948A"), accent: hex("#E58A68"), onAccent: hex("#2A1810"),
        tiles: ["#4A3127", "#2F3D2C", "#36304A", "#463D22", "#263A4D", "#48303A"].map(hex),
        inks: ["#F2A383", "#9BC98B", "#B7A6EE", "#E8C766", "#8FC0EE", "#EE9AAE"].map(hex))
}

/// The card every pilot widget sits in.
struct PilotCard<Content: View>: View {
    let skin: PilotSkin
    var fill: Color?
    @ViewBuilder var content: Content

    var body: some View {
        content
            .padding(16)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .background(RoundedRectangle(cornerRadius: 22, style: .continuous).fill(fill ?? skin.card))
            .overlay(RoundedRectangle(cornerRadius: 22, style: .continuous).strokeBorder(fill == nil ? skin.border : .clear, lineWidth: 1))
    }
}

private extension MailMessage {
    /// A steady category per sender, so a person keeps their color.
    var hue: Int {
        var h: UInt32 = 2_166_136_261  // FNV-1a spreads short names across the palette
        for u in senderName.unicodeScalars { h = (h ^ u.value) &* 16_777_619 }
        return Int(h % 6)
    }
    var initial: String { senderName.first.map { String($0).uppercased() } ?? "?" }
}

private struct Avatar: View {
    let message: MailMessage
    let skin: PilotSkin
    var size: CGFloat = 26

    var body: some View {
        Text(message.initial)
            .font(.system(size: size * 0.44, weight: .semibold))
            .foregroundStyle(skin.tile(message.hue))
            .frame(width: size, height: size)
            .background(Circle().fill(skin.ink(message.hue)))
    }
}

private struct Title: View {
    let skin: PilotSkin
    var trailing: String?

    var body: some View {
        HStack {
            Text("Gmail").font(.system(size: 15)).foregroundStyle(skin.text)
            Spacer()
            if let trailing {
                Text(trailing)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(skin.accent)
                    .padding(.horizontal, 9).padding(.vertical, 3)
                    .background(Capsule().fill(skin.accent.opacity(0.14)))
            }
        }
    }
}

// MARK: - A: sender tiles

struct MailPilotTiles: View {
    let skin: PilotSkin
    let mail: MailSnapshot
    let large: Bool
    var now = Date()

    var body: some View {
        PilotCard(skin: skin) {
            VStack(alignment: .leading, spacing: 10) {
                Title(skin: skin, trailing: "\(mail.unread) new")
                let shown = Array(mail.messages.prefix(large ? 4 : 2))
                LazyVGrid(columns: [GridItem(.flexible(), spacing: 8), GridItem(.flexible(), spacing: 8)], spacing: 8) {
                    ForEach(shown) { tile($0) }
                }
                if large {
                    Spacer(minLength: 0)
                    HStack(spacing: 6) {
                        ForEach(mail.messages.dropFirst(4).prefix(3)) { Avatar(message: $0, skin: skin, size: 22) }
                        Text("and \(max(0, mail.unread - 4)) more").font(.system(size: 12)).foregroundStyle(skin.secondary)
                        Spacer()
                        Text("Open inbox")
                            .font(.system(size: 12, weight: .medium)).foregroundStyle(skin.onAccent)
                            .padding(.horizontal, 12).padding(.vertical, 6)
                            .background(Capsule().fill(skin.accent))
                    }
                }
            }
        }
    }

    private func tile(_ m: MailMessage) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Avatar(message: m, skin: skin, size: 22)
                Text(m.senderName).font(.system(size: 12, weight: .semibold)).foregroundStyle(skin.text).lineLimit(1)
                Spacer(minLength: 0)
                Text(MailRead.age(m.received, now: now)).font(.system(size: 11)).foregroundStyle(skin.ink(m.hue))
            }
            Text(m.subject).font(.system(size: 12)).foregroundStyle(skin.text.opacity(0.75)).lineLimit(2)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(10)
        .frame(maxWidth: .infinity, minHeight: large ? 96 : 84, alignment: .topLeading)
        .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(skin.tile(m.hue)))
    }
}

// MARK: - B: envelope stack

struct MailPilotStack: View {
    let skin: PilotSkin
    let mail: MailSnapshot
    let large: Bool
    var now = Date()

    var body: some View {
        PilotCard(skin: skin) {
            if large {
                VStack(alignment: .leading, spacing: 0) {
                    Title(skin: skin)
                    count(56).padding(.top, 10)
                    Spacer(minLength: 0)
                    stack(width: 300, height: 78).frame(maxWidth: .infinity)
                    Spacer(minLength: 0)
                    Text("Also from " + mail.messages.dropFirst().prefix(3).map(\.senderName).joined(separator: ", "))
                        .font(.system(size: 12)).foregroundStyle(skin.secondary).lineLimit(1)
                }
            } else {
                HStack(alignment: .center, spacing: 14) {
                    VStack(alignment: .leading, spacing: 0) {
                        Title(skin: skin)
                        Spacer(minLength: 0)
                        count(44)
                    }
                    .frame(width: 92)
                    stack(width: 196, height: 70)
                }
            }
        }
    }

    private func count(_ size: CGFloat) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("\(mail.unread)").font(.system(size: size, weight: .regular)).foregroundStyle(skin.text)
            Text("unread").font(.system(size: 13)).foregroundStyle(skin.secondary)
        }
    }

    private func stack(width: CGFloat, height: CGFloat) -> some View {
        let shown = Array(mail.messages.prefix(3))
        return ZStack(alignment: .bottom) {
            ForEach(Array(shown.enumerated().reversed()), id: \.element.id) { i, m in
                envelope(m, front: i == 0)
                    .frame(width: width - CGFloat(i) * 24, height: height)
                    .offset(y: CGFloat(-i) * 9)
            }
        }
        .frame(width: width, height: height + 18, alignment: .bottom)
    }

    private func envelope(_ m: MailMessage, front: Bool) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Avatar(message: m, skin: skin, size: 30)
            VStack(alignment: .leading, spacing: 2) {
                HStack {
                    Text(m.senderName).font(.system(size: 13, weight: .semibold)).foregroundStyle(skin.text).lineLimit(1)
                    Spacer(minLength: 4)
                    Text(MailRead.age(m.received, now: now)).font(.system(size: 11)).foregroundStyle(skin.secondary)
                }
                Text(m.subject).font(.system(size: 12)).foregroundStyle(skin.text.opacity(0.75)).lineLimit(2)
            }
        }
        .opacity(front ? 1 : 0)
        .padding(12)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(front ? skin.card : skin.tile(m.hue)))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(skin.border, lineWidth: front ? 1 : 0))
        .shadow(color: .black.opacity(front ? 0.08 : 0), radius: 6, y: 2)
    }
}

// MARK: - C: timeline

struct MailPilotTimeline: View {
    let skin: PilotSkin
    let mail: MailSnapshot
    let large: Bool
    var now = Date()

    var body: some View {
        PilotCard(skin: skin) {
            VStack(alignment: .leading, spacing: 8) {
                HStack(alignment: .firstTextBaseline) {
                    Text("Gmail").font(.system(size: 15)).foregroundStyle(skin.text)
                    Spacer()
                    Text("\(mail.unread)").font(.system(size: large ? 30 : 22, weight: .regular)).foregroundStyle(skin.text)
                    Text("unread").font(.system(size: 12)).foregroundStyle(skin.secondary)
                }
                ForEach(mail.messages.prefix(large ? 6 : 2)) { row($0) }
            }
        }
    }

    private func row(_ m: MailMessage) -> some View {
        HStack(spacing: 10) {
            Text(MailRead.age(m.received, now: now))
                .font(.system(size: 11)).foregroundStyle(skin.secondary)
                .frame(width: 30, alignment: .trailing)
            HStack(spacing: 8) {
                Circle().fill(skin.ink(m.hue)).frame(width: 7, height: 7)
                Text(m.senderName).font(.system(size: 12, weight: .semibold)).foregroundStyle(skin.text).lineLimit(1)
                Text(m.subject).font(.system(size: 12)).foregroundStyle(skin.text.opacity(0.7)).lineLimit(1)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 10).padding(.vertical, 8)
            .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(skin.tile(m.hue)))
        }
    }
}

// MARK: - Hero (the one full-color card on a screen)

struct MailPilotHero: View {
    let skin: PilotSkin
    let mail: MailSnapshot

    var body: some View {
        PilotCard(skin: skin, fill: skin.accent) {
            VStack(alignment: .leading, spacing: 0) {
                Text("Gmail").font(.system(size: 15)).foregroundStyle(skin.onAccent.opacity(0.85))
                Spacer(minLength: 0)
                Text("\(mail.unread)").font(.system(size: 46, weight: .regular)).foregroundStyle(skin.onAccent)
                HStack(spacing: -6) {
                    ForEach(mail.messages.prefix(3)) { m in
                        Text(m.initial)
                            .font(.system(size: 10, weight: .semibold)).foregroundStyle(skin.accent)
                            .frame(width: 22, height: 22)
                            .background(Circle().fill(skin.onAccent))
                            .overlay(Circle().strokeBorder(skin.accent, lineWidth: 2))
                    }
                    Text("unread").font(.system(size: 12)).foregroundStyle(skin.onAccent.opacity(0.85)).padding(.leading, 12)
                }
            }
        }
    }
}

/// The comparison sheet: each structure in medium and large, in each skin.
struct MailPilotSheet: View {
    var now = Date()

    private let medium = CGSize(width: 352, height: 168)
    private let large = CGSize(width: 352, height: 352)
    private let small = CGSize(width: 168, height: 168)

    var body: some View {
        let mail = MailSnapshot.sample(now: now)
        VStack(spacing: 0) {
            ForEach([PilotSkin.paper, PilotSkin.dark], id: \.name) { skin in
                VStack(alignment: .leading, spacing: 14) {
                    Text(skin.name).font(.system(size: 20)).foregroundStyle(skin.text)
                    HStack(alignment: .top, spacing: 24) {
                        labeled("A · Sender tiles", skin) {
                            MailPilotTiles(skin: skin, mail: mail, large: false, now: now).frame(width: medium.width, height: medium.height)
                            MailPilotTiles(skin: skin, mail: mail, large: true, now: now).frame(width: large.width, height: large.height)
                        }
                        labeled("B · Envelope stack", skin) {
                            MailPilotStack(skin: skin, mail: mail, large: false, now: now).frame(width: medium.width, height: medium.height)
                            MailPilotStack(skin: skin, mail: mail, large: true, now: now).frame(width: large.width, height: large.height)
                        }
                        labeled("C · Timeline", skin) {
                            MailPilotTimeline(skin: skin, mail: mail, large: false, now: now).frame(width: medium.width, height: medium.height)
                            MailPilotTimeline(skin: skin, mail: mail, large: true, now: now).frame(width: large.width, height: large.height)
                        }
                        labeled("Hero (small)", skin) {
                            MailPilotHero(skin: skin, mail: mail).frame(width: small.width, height: small.height)
                        }
                    }
                }
                .padding(32)
                .frame(maxWidth: .infinity, alignment: .topLeading)
                .background(skin.canvas)
            }
        }
    }

    private func labeled<C: View>(_ title: String, _ skin: PilotSkin, @ViewBuilder _ content: () -> C) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(title).font(.system(size: 13, weight: .medium)).foregroundStyle(skin.secondary)
            content()
        }
    }
}
