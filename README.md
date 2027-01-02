# Talku (ﾄｰｸﾕｰ･ﾀﾙｸ)

2人だけのトークアプリ。iOS 26以降。決まったことと、これからの予定は [PLAN.md](PLAN.md)。

## iPhoneに入れる

1. [Actions](https://github.com/ffuime/talku/actions/workflows/build.yml) の最新の成功した実行から `Talku-ipa` をダウンロードし、展開して `Talku.ipa` を取り出す
2. Sideloadly や AltStore などで、自分のApple IDで署名して入れる(無料のApple IDでは7日ごとに入れ直す)

ライブアクティビティを使うので、署名のときに「App Extensionを取り除く」などの設定は選ばない。

## 紐付けと通知

- 片方が「相手を招待」を押し、QRコード・リンク・招待コードのどれかを送る。2人そろうと招待は無効になる
- 通知は [Bark](https://apps.apple.com/app/id1403753865) を通して届く。2人とも入れて、「設定 > Bark」でキーを登録する
- 相手が入れなくなったら「設定 > 招待し直す」。同じ席に戻り、トークもそのまま使える
- 「設定 > 紐付けを解除」は自分だけが抜ける。2人とも解除すると、サーバーからも全部消える

## 仕組み

- `server/`: Cloudflare Worker。カップル1組につき Durable Object を1つ使い、トークの保存・配信と、Barkへの通知を受け持つ。通信は暗号化されるが、保存の中身は暗号化していない
- アプリは、手元の操作をすぐ画面に出し、あとからサーバーとそろえる。サーバーからはWebSocketで「変わった」ことだけが届く
- `Shared/`: アプリとライブアクティビティ(`TalkuWidgets/`)の両方に入る
- **このリポジトリは公開なので、Barkのキーや2人の情報をコミットしない**

## 開発

- フォルダに置いたファイルは自動でプロジェクトに入る
- フォントの本体は `server/assets/fonts/`。アプリは、選ばれたものだけを受け取る。どれも再配布できるライセンスで、ライセンス文も一緒に入れてある。LINE Seed JP・無心・木漏れ日ゴシック・ひぐれゴシックは、行の上端と下端だけを `tools/font-lines.py` で直した。足したら `tools/font-samples.py` で、選ぶ画面の見本(`Talku/Fonts/`)を書き出す
- アイコンは [Qicons](https://ffui.me/qicons/)。使うものを `tools/export-qicons.mjs` の一覧に足し、`node tools/export-qicons.mjs` で書き出す。通知に出すアイコンは、続けて `node tools/export-notice-icons.mjs` で `server/assets` に書き出す
- pushすると、GitHub Actionsが署名なしのIPAを作り、シミュレータで操作を通して画面を撮る
- サーバーは、`server/` で `npx wrangler dev --var BARK:http://127.0.0.1:8799` のあと `node test.mjs`(日付の計算は `node unit.mjs`)で確かめ、`npx wrangler deploy` で公開する
- 起動引数 `-demo` で見本データ、`-demo -server <URL>` で手元のサーバーにつながる。`-asks YES` でロックの画面も出し、`-photo YES` で写真の背景にする(Debugビルドのみ)
