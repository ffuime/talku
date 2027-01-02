import CryptoKit
import LinkPresentation
import SwiftUI
import UniformTypeIdentifiers

/// リンク先の題名と絵。一度取ってきたら、端末に残しておく
@MainActor @Observable
final class Links {
    struct Card: Codable, Equatable {
        var title: String?
        /// 絵の名前。中身は Files に置く
        var picture: String?
        /// 絵がなく、サイトのアイコンで代わりにしたもの。前の版で取ったものは nil で、取り直す
        var isIcon: Bool?
    }

    static let shared = Links()

    private(set) var cards: [String: Card] = [:]
    /// 取りに行ったもの。だめだったものも、次に開くまでは取り直さない
    @ObservationIgnored private var asked: [String: LPMetadataProvider] = [:]
    private static let name = "links.json"
    private static let detector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue)
    /// 「https://」のないリンク。日本語とつながっていても拾えるように、英数字だけを見る。1つめのかっこがドメイン
    private static let bare = try? NSRegularExpression(pattern: #"(?<![A-Za-z0-9@._%+/:-])((?:[A-Za-z0-9](?:[A-Za-z0-9-]{0,61}[A-Za-z0-9])?\.)+[A-Za-z]{2,24})(?::\d+)?(?:[/?](?:[A-Za-z0-9\-._~%!$&'()*+,;=:@/?#\[\]]*[A-Za-z0-9\-_~%&=+/#])?)?(?![A-Za-z0-9@-])"#)
    /// ドメインにもあるが、たいていはファイルの名前
    private static let files: Set = ["zip", "mov", "md"]

    private init() {
        if let data = try? Data(contentsOf: Files.cacheFolder.appending(path: Self.name)), let saved = try? JSONDecoder().decode([String: Card].self, from: data) { cards = saved }
    }

    /// 文の中の、はじめのリンク
    static func first(in text: String) -> URL? { find(in: text).first { $0.url.scheme == "https" && $0.url.host() != nil }?.url }

    /// 文の中のリンク。「https://」はなくてもいい
    static func find(in text: String) -> [(range: Range<String.Index>, url: URL)] {
        guard text.contains("."), let detector, let bare else { return [] }
        let all = NSRange(text.startIndex..., in: text)
        var found: [(range: Range<String.Index>, url: URL)] = detector.matches(in: text, range: all).compactMap { match in
            guard let url = match.url, let range = Range(match.range, in: text), ["http", "https"].contains(url.scheme), text[range].contains("://") else { return nil }
            return (range, url)
        }
        for match in bare.matches(in: text, range: all) {
            guard let range = Range(match.range, in: text), let hostRange = Range(match.range(at: 1), in: text), !found.contains(where: { $0.range.overlaps(range) }) else { continue }
            let host = String(text[hostRange])
            if range == hostRange, let end = host.split(separator: ".").last, files.contains(end.lowercased()) { continue }
            // 実際にあるドメインの形かどうか
            guard let hit = detector.firstMatch(in: host, range: NSRange(host.startIndex..., in: host)), hit.range.length == host.utf16.count,
                  let url = URL(string: "https://\(text[range])") else { continue }
            found.append((range, url))
        }
        return found.sorted { $0.range.lowerBound < $1.range.lowerBound }
    }

    func get(_ url: URL) async {
        let address = url.absoluteString
        guard cards[address]?.isIcon == nil, asked[address] == nil else { return }
        #if DEBUG
        if Demo.isOn { return }
        #endif
        let provider = LPMetadataProvider()
        provider.timeout = 15
        asked[address] = provider
        guard let found = await Self.fetch(provider, url) else { return }
        var card = Card(title: found.title, isIcon: found.isIcon)
        if let data = found.picture, let photo = await Files.photo(data, .light) {
            let key = "link-" + SHA256.hash(data: Data(address.utf8)).prefix(16).map { String(format: "%02x", $0) }.joined()
            Files.put(photo.data, key)
            card.picture = key
        }
        withAnimation { cards[address] = card }
        if let data = try? JSONEncoder().encode(cards) { Files.put(data, Self.name) }
    }

    func clear() {
        cards = [:]
        asked = [:]
    }

    private struct Found: Sendable { var title: String?, picture: Data?, isIcon = false }

    private static func fetch(_ provider: LPMetadataProvider, _ url: URL) async -> Found? {
        await withCheckedContinuation { done in
            provider.startFetchingMetadata(for: url) { @Sendable about, _ in
                guard let about else { return done.resume(returning: nil) }
                let title = about.title, isIcon = about.imageProvider == nil
                guard let image = about.imageProvider ?? about.iconProvider else { return done.resume(returning: Found(title: title)) }
                _ = image.loadDataRepresentation(for: .image) { @Sendable data, _ in done.resume(returning: Found(title: title, picture: data, isIcon: isIcon)) }
            }
        }
    }

    #if DEBUG
    func demo(_ address: String, _ card: Card) { cards[address] = card }
    #endif
}

/// 吹き出しの中に出す、リンク先。取れる前と後で高さを変えず、トークが動かないようにする
struct LinkCard: View {
    private static let side: CGFloat = 54

    let url: URL
    @Environment(\.openURL) private var openURL

    var body: some View {
        let card = Links.shared.cards[url.absoluteString], host = (url.host() ?? "").replacing(#/^www\./#, with: "")
        Button { openURL(url) } label: {
            HStack(spacing: 10) {
                ZStack {
                    if let picture = card?.picture {
                        // 透けた絵は、白の上に載せる
                        Color.white
                        if card?.isIcon == true {
                            FileImage(key: picture, maxPixel: 300).scaledToFit().frame(width: 32, height: 32).clipShape(.rect(cornerRadius: 7))
                        } else {
                            FileImage(key: picture, maxPixel: 300).scaledToFill().frame(width: Self.side, height: Self.side)
                        }
                    } else {
                        QIcon(name: "link", size: 22).opacity(0.6)
                    }
                }
                .frame(width: Self.side, height: Self.side)
                .background(ForegroundStyle().opacity(0.1))
                .clipShape(.rect(cornerRadius: 9))
                VStack(alignment: .leading, spacing: 2) {
                    if let title = card?.title, !title.isEmpty {
                        Text(title).font(.ui(.footnote, .semibold)).lineLimit(2)
                        Text(host).font(.ui(.caption2)).lineLimit(1).opacity(0.7)
                    } else {
                        Text(host).font(.ui(.footnote, .semibold)).lineLimit(1)
                    }
                }
                .multilineTextAlignment(.leading)
                Spacer(minLength: 0)
            }
            .padding(6)
            .frame(maxWidth: 236)
            .background(ForegroundStyle().opacity(0.08), in: .rect(cornerRadius: 13))
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("link-card")
        .task(id: url) { await Links.shared.get(url) }
    }
}
