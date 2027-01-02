import SwiftUI

/// アプリ情報
struct AboutScreen: View {
    private static let links = [("アイコン", "Qicons", "https://ffui.me/qicons/"), ("ソースコード", "GitHub", "https://github.com/ffuime/talku"), ("通知", "Bark", "https://github.com/Finb/Bark")]

    /// フォントと、そのライセンス文
    private static let fonts = [("油性マジック", "YuseiMagic"), ("小杉丸ゴシック", "KosugiMaru"), ("LINE Seed JP", "LINESeedJP"), ("ドットゴシック16", "DotGothic16"),
                                ("無心", "Mushin"), ("木漏れ日ゴシック", "KomorebiGothic"), ("ひぐれゴシック", "HigureGothic")]

    private static func info(_ key: String) -> String { Bundle.main.infoDictionary?[key] as? String ?? "" }

    var body: some View {
        Form {
            Section {
                VStack(spacing: 8) {
                    Image("Mark").resizable().scaledToFit().frame(width: 92, height: 92).clipShape(.rect(cornerRadius: 21, style: .continuous)).accessibilityHidden(true)
                    Text(verbatim: "Talku").font(.ui(.title2, .bold))
                    Text(verbatim: "ﾄｰｸﾕｰ･ﾀﾙｸ").font(.ui(.footnote)).foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity)
            }
            .listRowBackground(Color.clear)
            Section {
                LabeledContent("バージョン", value: Self.info("CFBundleShortVersionString"))
                LabeledContent("ビルド", value: Self.info("CFBundleVersion"))
                LabeledContent("つくった人", value: "QYOBI")
            }
            Section {
                ForEach(Self.links, id: \.0) { title, name, address in
                    if let url = URL(string: address) { Link(destination: url) { LabeledContent(title) { Text(verbatim: name) } }.foregroundStyle(Color.primary) }
                }
            }
            Section("フォントのライセンス") {
                ForEach(Self.fonts, id: \.1) { title, file in
                    NavigationLink(title) { LicenseScreen(title: title, file: file) }
                }
            }
            if let problem = Store.shared.problem { Section { Text(problem).font(.ui(.footnote)).foregroundStyle(.red) } }
        }
        .formLook()
        .tint(Color.brand)
        .navigationTitle("アプリ情報")
        .navigationBarTitleDisplayMode(.inline)
    }
}

private struct LicenseScreen: View {
    let title: String
    let file: String

    var body: some View {
        ScrollView {
            Text(Bundle.main.url(forResource: "License-\(file)", withExtension: "txt").flatMap { try? String(contentsOf: $0, encoding: .utf8) } ?? "")
                .font(.ui(.footnote))
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(20)
        }
        .background(Color.group)
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(.inline)
    }
}

/// 利用規約やプライバシーポリシー
struct PaperScreen: View {
    let paper: Paper

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                ForEach(paper.parts, id: \.title) { part in
                    VStack(alignment: .leading, spacing: 8) {
                        Text(part.title).font(.ui(.headline)).accessibilityAddTraits(.isHeader)
                        Text(part.text).font(.ui(.subheadline)).lineSpacing(5)
                    }
                }
                if let url = URL(string: "https://github.com/ffuime") { Link("GitHub", destination: url).font(.ui(.subheadline, .medium)) }
                Text("2027年1月2日\nQYOBI").font(.ui(.footnote)).foregroundStyle(.secondary)
            }
            .textSelection(.enabled)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(20)
        }
        .background(Color.group)
        .tint(Color.brand)
        .navigationTitle(paper.title)
        .navigationBarTitleDisplayMode(.inline)
    }
}

enum Paper {
    case terms, privacy

    var title: String { self == .terms ? "利用規約" : "プライバシーポリシー" }

    var parts: [(title: String, text: String)] {
        switch self {
        case .terms: [
            ("はじめに", "この規約は、QYOBI(以下「開発者」)がつくるアプリ「Talku」(以下「本アプリ」)を使うときの約束です。本アプリを使った時点で、この規約に同意したものとします。"),
            ("使える人", "本アプリは、招待でつながった2人で使うものです。未成年の方は、保護者の同意を得て使ってください。"),
            ("アカウント", "本アプリを使うための鍵は、それぞれのiPhoneに保存されます。iPhoneや招待コードは、自分で管理してください。ほかの人に使われて起きた損害について、開発者は責任を負いません。"),
            ("してはいけないこと", "次のことをしてはいけません。\n・法律に反すること、またはそれを助けること\n・相手や第三者の権利、名誉、プライバシーを傷つけること\n・相手の同意なく、私的な写真や内容をほかの人に渡すこと\n・サーバーに大きな負担をかけたり、不正に入ろうとしたりすること"),
            ("送った内容", "送った文や写真などの権利は、送った人のものです。開発者は、届けることと保存することのためにだけ扱います。"),
            ("保存と上限", "写真とファイルの保存には上限があります。半年より前の写真は、ピン留めしたものを除いて、自動で小さくなります。大切なものは、ほかの場所にも保存してください。"),
            ("変更と終了", "開発者は、本アプリの内容を変えたり、提供をやめたりすることがあります。やめるときは、できるだけ前もってアプリの中かGitHubで知らせます。"),
            ("保証と責任", "本アプリは、そのままの状態で提供します。止まらないこと、データが消えないこと、通知が必ず届くことは保証しません。本アプリを使って起きた損害について、開発者は、わざと、または重大な不注意による場合を除き、責任を負いません。ただし、法律で制限できない責任は除きます。"),
            ("規約の変更", "この規約は、必要に応じて変わることがあります。変わった内容は、アプリの中に載せたときから有効です。"),
            ("法律と裁判所", "この規約は日本の法律に従います。争いになったときは、開発者の住所地を管轄する裁判所を、第一審の裁判所とします。"),
            ("連絡先", "問い合わせは、GitHubで受け付けます。だれでも読める場所なので、個人の情報は書かないでください。"),
        ]
        case .privacy: [
            ("集める情報", "本アプリは、2人のトークを届けるために、次の情報をサーバーに保存します。\n・名前、アイコン、顔写真\n・メッセージ、写真、ファイル、音声、スタンプ、リアクション\n・自分で送った場所\n・つぶやき、いまの状況、記念日、トークルームの名前と設定\n・既読の位置と、メッセージを送った時刻\n・通知のためのBarkのキーと、通知の設定"),
            ("使いみち", "集めた情報は、2人のあいだで届けること、そろえること、通知することのためにだけ使います。広告や分析には使わず、行動の追跡もしません。"),
            ("保存する場所と守り方", "情報は、Cloudflare, Inc.のサーバーに保存します。サーバーは日本の外にあることがあります。iPhoneとサーバーのあいだの通信は暗号化しています。サーバーに保存した内容は、開発者が独自に暗号化しているわけではないため、技術的には開発者が見られる状態にあります。障害への対応や法律で必要な場合を除き、開発者が内容を見ることはありません。"),
            ("ほかの会社に渡る情報", "通知は、BarkとAppleのサーバーを通って届きます。通知に中身を出す設定のときは、メッセージの文もここを通ります。中身は「設定 > お知らせ」で隠せます。場所を選ぶときは、Appleの地図を使います。リンクのプレビューを出すときは、iPhoneがそのリンク先のサイトにつなぎます。これは「設定 > トーク」でオフにできます。このほかに、法律で必要な場合を除いて、第三者に情報を渡しません。"),
            ("iPhoneの機能", "カメラ、マイク、写真、位置情報は、それを使って送るときにだけ使います。位置情報を、知らないうちに集めることはありません。顔の情報はiPhoneの中だけで扱われ、本アプリには渡りません。ロックのパスワードは、このiPhoneの中だけに、元に戻せない形で保存します。"),
            ("入力中の表示", "文字を打っているあいだ、そのことだけを相手に伝えます。打っている内容は伝えず、サーバーにも残しません。"),
            ("保存する期間と削除", "情報は、本アプリを使っているあいだ保存します。2人のトークルームを削除すると、中のメッセージも消えます。「自分の画面から削除」は自分の画面から隠すもので、サーバーには残ります。「紐付けを解除」すると、そのiPhoneからトークが消え、相手には残ります。2人とも解除すると、サーバーからも全部消えます。すべての情報の削除を希望するときは、連絡してください。"),
            ("変更", "このポリシーが変わったときは、アプリの中に載せます。"),
            ("連絡先", "問い合わせは、GitHubで受け付けます。だれでも読める場所なので、個人の情報は書かないでください。"),
        ]
        }
    }
}
