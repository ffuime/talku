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
    }

    static let shared = Links()

    private(set) var cards: [String: Card] = [:]
    /// 取りに行ったもの。だめだったものも、次に開くまでは取り直さない
    @ObservationIgnored private var asked: [String: LPMetadataProvider] = [:]
    private static let name = "links.json"
    private static let detector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue)

    private init() {
        if let data = try? Data(contentsOf: Files.cacheFolder.appending(path: Self.name)), let saved = try? JSONDecoder().decode([String: Card].self, from: data) { cards = saved }
    }

    /// 文の中の、はじめのリンク
    static func first(in text: String) -> URL? {
        guard text.contains("https://") else { return nil }
        return detector?.matches(in: text, range: NSRange(text.startIndex..., in: text)).lazy.compactMap(\.url).first { $0.scheme == "https" && $0.host() != nil }
    }

    func get(_ url: URL) async {
        let address = url.absoluteString
        guard cards[address] == nil, asked[address] == nil else { return }
        #if DEBUG
        if Demo.isOn { return }
        #endif
        let provider = LPMetadataProvider()
        provider.timeout = 15
        asked[address] = provider
        guard let found = await Self.fetch(provider, url) else { return }
        var card = Card(title: found.title)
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

    private struct Found: Sendable { var title: String?, picture: Data? }

    private static func fetch(_ provider: LPMetadataProvider, _ url: URL) async -> Found? {
        await withCheckedContinuation { done in
            provider.startFetchingMetadata(for: url) { @Sendable about, _ in
                guard let about else { return done.resume(returning: nil) }
                let title = about.title
                guard let image = about.imageProvider ?? about.iconProvider else { return done.resume(returning: Found(title: title)) }
                _ = image.loadDataRepresentation(for: .image) { @Sendable data, _ in done.resume(returning: Found(title: title, picture: data)) }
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
                    QIcon(name: "link", size: 22).opacity(0.6)
                    if let picture = card?.picture { FileImage(key: picture, maxPixel: 300).scaledToFill().frame(width: Self.side, height: Self.side) }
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
