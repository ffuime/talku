import XCTest

/// 主な操作を通し、画面を撮る
final class TalkuUITests: XCTestCase {
    private var app: XCUIApplication!
    private let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")

    override func setUp() { continueAfterFailure = false }

    override func tearDown() {
        if (testRun?.failureCount ?? 0) > 0 { shot("99-failed-\(name.filter(\.isLetter))") }
    }

    private func launch(_ arguments: String...) {
        app = XCUIApplication()
        app.launchArguments = ["-demo"] + arguments
        app.launch()
    }

    private func shot(_ name: String) {
        Thread.sleep(forTimeInterval: 1)
        let png = XCUIScreen.main.screenshot().pngRepresentation
        if let folder = ProcessInfo.processInfo.environment["SHOTS_DIR"] {
            try? png.write(to: URL(filePath: folder).appending(path: "\(name).png"))
        }
    }

    private func row(_ title: String) -> XCUIElement {
        app.cells.containing(NSPredicate(format: "label CONTAINS %@", title)).firstMatch
    }

    private func text(_ part: String) -> XCUIElement {
        app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", part)).firstMatch
    }

    private func drag(_ element: XCUIElement, from: CGFloat, to: CGFloat) {
        element.coordinate(withNormalizedOffset: CGVector(dx: from, dy: 0.5))
            .press(forDuration: 0.05, thenDragTo: element.coordinate(withNormalizedOffset: CGVector(dx: to, dy: 0.5)))
    }

    /// キーボードの上の、見える所まで少しずつ送る
    private func reveal(_ element: XCUIElement) {
        let height = app.frame.height
        for _ in 0..<16 {
            let y = element.exists ? element.frame.midY : -1
            if y > height * 0.2, y < height * 0.44 { return }
            // 上にあるなら下へ、下にあるなら上へ引く
            let (from, to) = y < height * 0.3 ? (0.28, 0.44) : (0.44, 0.28)
            app.coordinate(withNormalizedOffset: CGVector(dx: 0.06, dy: from))
                .press(forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.06, dy: to)), withVelocity: .slow, thenHoldForDuration: 0.2)
        }
    }

    func testHome() {
        launch()
        XCTAssertTrue(row("メイン").waitForExistence(timeout: 30))
        shot("01-home")

        // 左へ払うと非表示・削除
        drag(row("ちょいメモ"), from: 0.7, to: 0.35)
        XCTAssertTrue(app.buttons["削除"].waitForExistence(timeout: 5))
        shot("02-swipe-left")
        print("LOW 払った行 \(row("ちょいメモ").frame)")
        XCTAssertFalse(app.buttons["編集"].exists)
        drag(row("ちょいメモ"), from: 0.2, to: 0.6)
        XCTAssertTrue(app.buttons["削除"].waitForNonExistence(timeout: 5))

        // 右へ払うと既読・ピン留め・編集
        drag(row("ちょいメモ"), from: 0.25, to: 0.7)
        XCTAssertTrue(app.buttons["編集"].waitForExistence(timeout: 5))
        shot("04-swipe-right")
        app.buttons["編集"].firstMatch.tap()
        XCTAssertTrue(app.buttons["保存"].waitForExistence(timeout: 5))
        shot("03-editor")
        app.buttons["閉じる"].firstMatch.tap()
        XCTAssertTrue(app.buttons["保存"].waitForNonExistence(timeout: 5))

        drag(row("ちょいメモ"), from: 0.25, to: 0.7)
        XCTAssertTrue(app.buttons["既読"].waitForExistence(timeout: 5))
        app.buttons["既読"].firstMatch.tap()

        // 払いきって削除。やめたら戻る
        drag(row("ちょいメモ"), from: 0.95, to: 0.02)
        XCTAssertTrue(app.alerts.buttons["キャンセル"].waitForExistence(timeout: 5))
        shot("05-delete")
        app.alerts.buttons["キャンセル"].tap()
        XCTAssertTrue(row("ちょいメモ").waitForExistence(timeout: 5))

        row("ちょいメモ").press(forDuration: 1.2)
        XCTAssertTrue(app.buttons["通知OFF"].waitForExistence(timeout: 5))
        shot("06-menu")
        app.buttons["通知OFF"].firstMatch.tap()
        XCTAssertTrue(app.buttons["通知OFF"].waitForNonExistence(timeout: 5))

        // 長押しで出る見本を押すと、そのルームが開く
        row("メイン").press(forDuration: 1.2)
        XCTAssertTrue(app.buttons["非表示"].waitForExistence(timeout: 5))
        shot("06-preview")
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.4)).tap()
        XCTAssertTrue(app.descendants(matching: .any)["message-text"].firstMatch.waitForExistence(timeout: 8))
        shot("06-preview-opened")
        app.navigationBars.buttons.firstMatch.tap()
        XCTAssertTrue(app.buttons["選択"].waitForExistence(timeout: 5))

        // 選んでまとめて非表示にし、設定から戻す
        app.buttons["選択"].firstMatch.tap()
        row("ちょいメモ").tap()
        row("旅行の計画").tap()
        shot("07-select")
        app.buttons["非表示"].firstMatch.tap()
        XCTAssertTrue(row("旅行の計画").waitForNonExistence(timeout: 5))
        app.buttons["設定"].firstMatch.tap()
        XCTAssertTrue(app.buttons["閉じる"].waitForExistence(timeout: 5))
        shot("08-settings")
        open("非表示のルーム")
        XCTAssertTrue(app.buttons["表示する"].firstMatch.waitForExistence(timeout: 5))
        app.buttons["表示する"].firstMatch.tap()
        shot("09-hidden")
    }

    /// 手元のサーバーから受け取る。どのフォントでも、入力欄の文字が切れない
    func testFonts() {
        for font in ["seed", "mushin", "komorebi", "higure"] {
            app = XCUIApplication()
            app.launchArguments = ["-look.font", font, "-fonts", "http://127.0.0.1:8787", "-demo"]
            app.launch()
            XCTAssertTrue(row("メイン").waitForExistence(timeout: 30))
            row("メイン").tap()
            let field = app.descendants(matching: .any)["message-text"].firstMatch
            XCTAssertTrue(field.waitForExistence(timeout: 10))
            field.tap()
            field.typeText("qjgy あ永")
            // 受け取り終わると、その場で切り替わる
            Thread.sleep(forTimeInterval: 3)
            shot("f-\(font)")
        }
    }

    func testRoom() {
        launch()
        XCTAssertTrue(row("メイン").waitForExistence(timeout: 30))
        row("メイン").tap()
        let field = app.descendants(matching: .any)["message-text"].firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        shot("20-room")
        field.tap()
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 10))
        shot("21-keyboard")
        // キーボードのすぐ上に、最後のメッセージが見えている
        let last = text("中で待ってて").frame
        XCTAssertEqual(last.maxX, app.frame.width - 24, accuracy: 6)
        XCTAssertTrue(last.maxY < field.frame.minY + 4 && last.maxY > app.frame.height * 0.35, "\(last)")
        field.typeText("good\nmorning")
        shot("22-typing")
        app.buttons["送信"].firstMatch.tap()
        XCTAssertTrue(text("morning").waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["送信"].waitForNonExistence(timeout: 5))
        shot("23-sent")
        // 続けて送ると、前の吹き出しのしっぽが消えて、角がつながる
        for (text, name) in [("ok", "23-sent-second"), ("see you", "23-sent-third")] {
            field.typeText(text)
            app.buttons["送信"].firstMatch.tap()
            XCTAssertTrue(self.text(text).waitForExistence(timeout: 5))
            XCTAssertTrue(app.buttons["送信"].waitForNonExistence(timeout: 5))
            shot(name)
        }
        app.swipeDown(velocity: .fast)
        app.swipeDown(velocity: .fast)
        shot("24-scrolled")
        if app.buttons["いちばん下へ"].waitForExistence(timeout: 3) { app.buttons["いちばん下へ"].tap() }
        shot("25-bottom")
        app.navigationBars.buttons.firstMatch.tap()
        XCTAssertTrue(row("ヒミツのこと").waitForExistence(timeout: 5))
        row("ヒミツのこと").tap()
        XCTAssertTrue(text("誰にも言わないでね").waitForExistence(timeout: 5))
        shot("26-locked-room")
    }

    /// 内容を隠したメッセージと、上に貼り付く日付
    func testFog() {
        launch("-fog", "YES")
        XCTAssertTrue(row("メイン").waitForExistence(timeout: 30))
        // 一覧にも、中身は出さない
        XCTAssertTrue(text("1件のメッセージ").exists)
        XCTAssertFalse(text("ハンバーグ").exists)
        shot("d0-home")
        row("メイン").tap()
        let field = app.descendants(matching: .any)["message-text"].firstMatch, fog = text("隠されたメッセージ")
        XCTAssertTrue(field.waitForExistence(timeout: 8))
        XCTAssertTrue(fog.waitForExistence(timeout: 5))
        XCTAssertFalse(text("ハンバーグ").exists)
        shot("d1-fog")
        // 長押しのメニューからも、中身は取り出せない
        menu(fog)
        XCTAssertTrue(app.buttons["ピン留め"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["コピー"].exists)
        shot("d1-menu")
        app.buttons["ピン留め"].firstMatch.tap()
        XCTAssertTrue(app.buttons["選択"].waitForNonExistence(timeout: 5))
        Thread.sleep(forTimeInterval: 1)
        fog.tap()
        XCTAssertTrue(text("ハンバーグ").waitForExistence(timeout: 5))
        XCTAssertTrue(fog.waitForNonExistence(timeout: 5))
        shot("d2-open")
        // 自分が送ったものも、タップするまで霧のまま
        field.tap()
        field.typeText("surprise")
        menu(app.buttons["送信"].firstMatch)
        XCTAssertTrue(app.buttons["内容を隠して送信"].waitForExistence(timeout: 5))
        app.buttons["内容を隠して送信"].firstMatch.tap()
        XCTAssertTrue(fog.waitForExistence(timeout: 5))
        XCTAssertFalse(text("surprise").exists)
        shot("d3-sent")
        fog.tap()
        XCTAssertTrue(text("surprise").waitForExistence(timeout: 5))
        XCTAssertTrue(fog.waitForNonExistence(timeout: 5))
        shot("d4-sent-open")

        // さかのぼると、その日の日付が上に貼り付く
        let day = app.descendants(matching: .any)["day-pin"].firstMatch
        var seen: [String] = []
        for index in 0..<9 {
            app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.25))
                .press(forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.37)), withVelocity: .slow, thenHoldForDuration: 0.3)
            shot("d5-day-\(index)")
            if day.exists {
                seen.append(day.label)
                XCTAssertLessThan(day.frame.midY, app.frame.height * 0.2)
            }
        }
        print("DAYS \(seen)")
        XCTAssertGreaterThan(Set(seen).count, 1, "\(seen)")
    }

    /// 設定の中で、見える所まで送ってから押す
    private func open(_ title: String) {
        let item = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", title)).firstMatch
        for _ in 0..<8 where !(item.exists && item.isHittable && item.frame.maxY < app.frame.height - 40) { app.swipeUp(velocity: .slow) }
        item.tap()
    }

    /// 「@」で選んだルームにも届き、行き来できる
    func testMention() {
        launch()
        XCTAssertTrue(row("ちょいメモ").waitForExistence(timeout: 30))
        row("ちょいメモ").tap()
        let field = app.descendants(matching: .any)["message-text"].firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        field.tap()
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 10))
        field.typeText("@")
        XCTAssertTrue(app.buttons["@旅行の計画"].waitForExistence(timeout: 5))
        shot("90-mention")
        app.buttons["@旅行の計画"].firstMatch.tap()
        XCTAssertTrue(app.buttons["@旅行の計画"].waitForNonExistence(timeout: 5))
        field.typeText("hotel")
        app.buttons["送信"].firstMatch.tap()
        let sent = text("@旅行の計画 hotel")
        XCTAssertTrue(sent.waitForExistence(timeout: 5))
        shot("91-mention-sent")
        // 半分だけ下げると戻り、下まで引くと閉じる
        let start = field.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        start.press(forDuration: 0.03, thenDragTo: start.withOffset(CGVector(dx: 0, dy: 290)), withVelocity: .slow, thenHoldForDuration: 0.1)
        XCTAssertTrue(app.keyboards.firstMatch.waitForNonExistence(timeout: 5))
        shot("92-keyboard-closed")
        sent.coordinate(withNormalizedOffset: CGVector(dx: 0.3, dy: 0.4)).tap()
        XCTAssertTrue(text("@ちょいメモより").waitForExistence(timeout: 8))
        shot("93-mention-room")
        text("@ちょいメモより").tap()
        XCTAssertTrue(sent.waitForExistence(timeout: 8))
        shot("94-mention-back")
    }

    /// 細かい設定
    func testSettings() {
        launch()
        XCTAssertTrue(row("メイン").waitForExistence(timeout: 30))
        app.buttons["設定"].firstMatch.tap()
        XCTAssertTrue(app.buttons["閉じる"].waitForExistence(timeout: 5))
        func visit(_ title: String, _ shotName: String, _ check: () -> Void = {}) {
            open(title)
            XCTAssertTrue(app.navigationBars[title].waitForExistence(timeout: 5), title)
            check()
            shot(shotName)
            app.navigationBars[title].buttons.firstMatch.tap()
            XCTAssertTrue(app.navigationBars["設定"].waitForExistence(timeout: 5))
        }
        visit("トーク", "a1-talk") { app.buttons["ラベンダー"].firstMatch.tap() }
        visit("背景", "a2-backdrop") { app.buttons["アオゾラ"].firstMatch.tap() }
        visit("お知らせ", "a3-alerts") { app.switches["音を鳴らさない"].firstMatch.switches.firstMatch.tap() }
        visit("リアクション", "a4-reactions")
        shot("a5-settings-middle")
        visit("容量", "a6-storage") { XCTAssertTrue(text("メッセージ").waitForExistence(timeout: 5)) }
        app.swipeUp()
        shot("a7-settings-bottom")
        app.buttons["閉じる"].firstMatch.tap()
        row("メイン").tap()
        XCTAssertTrue(app.descendants(matching: .any)["message-text"].firstMatch.waitForExistence(timeout: 5))
        shot("a8-room")
    }

    /// 混んだMacでは、メニューが出るまで3秒近くかかることがある。先に離すと、ただのタップになる
    private func menu(_ element: XCUIElement) { element.press(forDuration: 3.5) }

    /// 吹き出しのメニューが入力欄のそばに出ても、選べる
    func testLowMenu() {
        launch()
        XCTAssertTrue(row("旅行の計画").waitForExistence(timeout: 30))
        row("旅行の計画").tap()
        let mine = text("2日目に行こう"), field = app.descendants(matching: .any)["message-text"].firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        // これより低いと、iOSがメニューを上に出す
        let height = app.frame.height
        for _ in 0..<20 {
            let y = mine.exists ? mine.frame.midY : -1
            if y > height * 0.53, y < height * 0.56 { break }
            // 動き出すまでの分だけ、少し多めに引く
            let way = y < 0 ? 0.2 : max(-0.2, min(0.2, 0.545 - y / height)), from = way > 0 ? 0.3 : 0.5
            app.coordinate(withNormalizedOffset: CGVector(dx: 0.06, dy: from))
                .press(forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.06, dy: from + way + (way > 0 ? 0.012 : -0.012))), withVelocity: .slow, thenHoldForDuration: 0.2)
        }
        menu(mine)
        XCTAssertTrue(app.buttons["自分の画面から削除"].waitForExistence(timeout: 5))
        shot("b20-low-menu")
        // 入力欄にいちばん近い行を押す
        let bar = field.frame
        let rows = ["返信", "編集", "ピン留め", "コピー", "選択", "自分の画面から削除"].map { app.collectionViews.buttons[$0].firstMatch }.filter(\.exists)
        for row in rows { print("LOW", row.label, row.frame, bar) }
        let under = rows.min { abs($0.frame.midY - bar.midY) < abs($1.frame.midY - bar.midY) }!
        let name = under.label
        under.tap()
        print("LOW tapped", name)
        XCTAssertTrue(app.collectionViews.buttons["コピー"].waitForNonExistence(timeout: 5))
        shot("b21-low-menu-chosen")
    }

    /// 返信、編集、リアクション、スタンプ、送信予約、検索
    func testTalk() {
        // 1つ失敗しても、残りの画面を撮る
        continueAfterFailure = true
        launch()
        XCTAssertTrue(row("旅行の計画").waitForExistence(timeout: 30))
        row("旅行の計画").tap()
        let field = app.descendants(matching: .any)["message-text"].firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        shot("50-kinds")
        app.swipeDown()
        shot("51-kinds-above")

        // 左へ払って返信
        let wish = text("ここ行きたい")
        reveal(wish)
        drag(wish, from: 0.9, to: -0.2)
        XCTAssertTrue(app.buttons["返信をやめる"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 5))
        field.typeText("ok")
        shot("54-replying")
        app.buttons["送信"].firstMatch.tap()
        XCTAssertTrue(app.buttons["返信をやめる"].waitForNonExistence(timeout: 5))
        shot("55-replied")

        // 下へ払うと、キーボードが閉じる
        // 入力欄は低いので swipeDown() では動く距離が足りず、押しただけになる
        let start = field.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        start.press(forDuration: 0.03, thenDragTo: start.withOffset(CGVector(dx: 0, dy: 140)))
        XCTAssertTrue(app.keyboards.firstMatch.waitForNonExistence(timeout: 5))
        let mine = text("2日目に行こう")
        reveal(mine)
        menu(mine)
        XCTAssertTrue(app.buttons["自分の画面から削除"].waitForExistence(timeout: 5))
        shot("52-menu-mine")
        app.buttons["編集"].firstMatch.tap()
        XCTAssertTrue(app.buttons["編集をやめる"].waitForExistence(timeout: 5))
        shot("53-editing")
        app.buttons["編集をやめる"].firstMatch.tap()

        // キーボードの代わりにスタンプ
        app.buttons["スタンプ"].firstMatch.tap()
        XCTAssertTrue(app.buttons["ハート"].firstMatch.waitForExistence(timeout: 5))
        shot("56-stickers")
        // お気に入りに入れると、その分け方に並ぶ
        menu(app.buttons["ハート"].firstMatch)
        XCTAssertTrue(app.buttons["カテゴリ"].waitForExistence(timeout: 5))
        shot("56-stickers-menu")
        // 下の分け方にも同じ名前があるので、「カテゴリ」のすぐ上を押す
        app.buttons["カテゴリ"].coordinate(withNormalizedOffset: CGVector(dx: 0.4, dy: -0.5)).tap()
        XCTAssertTrue(app.buttons["カテゴリ"].waitForNonExistence(timeout: 5))
        app.buttons["お気に入り"].firstMatch.tap()
        XCTAssertTrue(app.buttons["ハート"].firstMatch.waitForExistence(timeout: 5))
        shot("56-stickers-liked")
        app.buttons["アップロード"].firstMatch.tap()
        XCTAssertTrue(app.buttons["スタンプを追加"].waitForExistence(timeout: 5))
        app.buttons["Qicons"].firstMatch.tap()
        XCTAssertTrue(app.buttons["ハート"].firstMatch.waitForExistence(timeout: 5))
        let low = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.9)), high = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.72))
        low.press(forDuration: 0.05, thenDragTo: high, withVelocity: .slow, thenHoldForDuration: 0.2)
        shot("56-stickers-scrolled")
        high.press(forDuration: 0.05, thenDragTo: low, withVelocity: .slow, thenHoldForDuration: 0.2)
        app.buttons["ハート"].firstMatch.tap()
        Thread.sleep(forTimeInterval: 1.2)
        shot("57-sticker-sent")
        // 送ったら、いちばん下の吹き出しまで見えている
        XCTAssertLessThan(text("いよいよ明日").frame.maxY, field.frame.minY)

        // 送信ボタンの長押しで送信予約
        field.tap()
        field.typeText("later")
        menu(app.buttons["送信"].firstMatch)
        XCTAssertTrue(app.buttons["送信予約"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["内容を隠して送信"].exists)
        shot("58-ways")
        app.buttons["送信予約"].firstMatch.coordinate(withNormalizedOffset: CGVector(dx: 0.4, dy: 0.5)).tap()
        XCTAssertTrue(app.buttons["予約"].waitForExistence(timeout: 5))
        shot("59-schedule")
        app.buttons["予約"].firstMatch.tap()
        XCTAssertTrue(app.buttons["予約"].waitForNonExistence(timeout: 5))
        shot("60-scheduled")
        XCTAssertLessThan(text("いよいよ明日").frame.maxY, field.frame.minY)

        app.navigationBars.buttons["検索"].firstMatch.tap()
        let search = app.textFields["メッセージを検索"]
        XCTAssertTrue(search.waitForExistence(timeout: 5))
        search.typeText("ok")
        shot("61-search")
        app.buttons["閉じる"].firstMatch.tap()

        app.buttons["その他"].firstMatch.tap()
        shot("62-more")
        app.buttons["ピン留め"].firstMatch.tap()
        XCTAssertTrue(app.buttons["閉じる"].waitForExistence(timeout: 5))
        shot("63-pins")
        // 一覧から押すと、その場所へ飛ぶ
        // 後ろに見えているトークの吹き出しではなく、一覧のほうを押す
        app.buttons.matching(NSPredicate(format: "label CONTAINS 'ここ行きたい'")).allElementsBoundByIndex.first(where: \.isHittable)?.tap()
        XCTAssertTrue(app.navigationBars["ピン留め"].waitForNonExistence(timeout: 5))
        Thread.sleep(forTimeInterval: 1)
        shot("64-jumped")
        // 写真の長押し。絵文字の列は、メニューが出ているあいだも押せる
        menu(app.buttons["photo"].firstMatch)
        XCTAssertTrue(app.buttons["選択"].waitForExistence(timeout: 5))
        shot("64-menu-photo")
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.03, dy: 0.5)).tap()
        XCTAssertTrue(app.buttons["選択"].waitForNonExistence(timeout: 5))
        // リアクションを選ぶと、メニューも閉じる
        menu(text("ここ行きたい"))
        XCTAssertTrue(app.buttons["👍"].waitForExistence(timeout: 5))
        app.buttons["👍"].firstMatch.tap()
        XCTAssertTrue(app.buttons["自分の画面から削除"].waitForNonExistence(timeout: 5))
        shot("64-reacted")
        menu(text("ここ行きたい"))
        XCTAssertTrue(app.buttons["返信"].waitForExistence(timeout: 5))
        shot("65-menu-partner")
        app.buttons["返信"].firstMatch.tap()
        XCTAssertTrue(app.buttons["返信ツリー"].waitForExistence(timeout: 5))
        shot("66-menu-reply")
        app.buttons["返信ツリー"].firstMatch.tap()
        XCTAssertTrue(app.buttons["閉じる"].waitForExistence(timeout: 5))
        shot("67-tree")
        // シートの中で送ると、いちばん下のメッセージへの返信になり、つながりの最後に並ぶ
        let inside = app.descendants(matching: .any).matching(identifier: "message-text").allElementsBoundByIndex.first(where: \.isHittable)
        inside?.tap()
        inside?.typeText("tree")
        app.buttons.matching(NSPredicate(format: "label == '送信'")).allElementsBoundByIndex.first(where: \.isHittable)?.tap()
        shot("67-tree-sent")
        let other = app.buttons.matching(NSPredicate(format: "label CONTAINS 'ほかの返信'")).firstMatch
        if other.exists { other.tap() }
        shot("67-tree-open")
    }

    /// パスワードのロック、アプリ情報、規約、背景の写真
    func testMore() {
        launch("-asks", "YES", "-photo", "YES")
        XCTAssertTrue(row("メイン").waitForExistence(timeout: 30))
        func code(_ digits: String) { for digit in digits { app.buttons[String(digit)].firstMatch.tap() } }
        app.buttons["設定"].firstMatch.tap()
        XCTAssertTrue(app.buttons["閉じる"].waitForExistence(timeout: 5))
        open("パスワード")
        XCTAssertTrue(text("新しいパスワード").waitForExistence(timeout: 5))
        code("12")
        shot("b1-passcode-new")
        code("34")
        XCTAssertTrue(text("もう一度入力").waitForExistence(timeout: 5))
        code("1234")
        XCTAssertTrue(text("もう一度入力").waitForNonExistence(timeout: 5))
        for (title, name) in [("アプリ情報", "b2-about"), ("利用規約", "b3-terms"), ("プライバシーポリシー", "b4-privacy")] {
            open(title)
            XCTAssertTrue(app.navigationBars[title].waitForExistence(timeout: 5), title)
            shot(name)
            app.navigationBars[title].buttons.firstMatch.tap()
            XCTAssertTrue(app.navigationBars["設定"].waitForExistence(timeout: 5))
        }
        app.swipeDown(velocity: .fast)
        app.swipeDown(velocity: .fast)
        open("背景")
        XCTAssertTrue(app.sliders["ぼかし"].waitForExistence(timeout: 5))
        shot("b5-blur")
        app.navigationBars["背景"].buttons.firstMatch.tap()
        open("トーク")
        XCTAssertTrue(app.sliders["吹き出しの丸み"].waitForExistence(timeout: 5))
        app.sliders["吹き出しの丸み"].adjust(toNormalizedSliderPosition: 0.3)
        shot("b6-corner")
        app.navigationBars["トーク"].buttons.firstMatch.tap()
        open("リアクション")
        app.buttons.matching(NSPredicate(format: "label BEGINSWITH '2つ目'")).firstMatch.tap()
        XCTAssertTrue(app.navigationBars["絵文字"].waitForExistence(timeout: 5))
        shot("b7-slot")
        // 日本語の入力は、打っても変換の途中になるので、英語でも探せることを見る
        let search = app.textFields["絵文字を検索"]
        search.tap()
        search.typeText("octopus")
        XCTAssertTrue(app.buttons["🐙"].firstMatch.waitForExistence(timeout: 5))
        shot("b7-search")
        app.navigationBars["絵文字"].buttons.firstMatch.tap()
        app.navigationBars["リアクション"].buttons.firstMatch.tap()
        // アカウントを2回開いても、写真が出ている
        for _ in 0..<2 {
            // 上まで戻っているときに払うと、シートが閉じてしまう
            let account = app.cells.containing(NSPredicate(format: "label CONTAINS '源'")).allElementsBoundByIndex
            if !account.contains(where: \.isHittable) { app.swipeDown() }
            app.cells.containing(NSPredicate(format: "label CONTAINS '源'")).allElementsBoundByIndex.last(where: \.isHittable)?.tap()
            XCTAssertTrue(app.navigationBars["アカウント"].waitForExistence(timeout: 5))
            XCTAssertTrue(app.buttons["写真を外す"].waitForExistence(timeout: 5))
            shot("b8-account")
            app.navigationBars["アカウント"].buttons.firstMatch.tap()
        }
        app.buttons["閉じる"].firstMatch.tap()

        // ロックしたルームは、パスワードを入れると開く
        row("ヒミツのこと").tap()
        XCTAssertTrue(text("パスワードを入力").waitForExistence(timeout: 10))
        code("1111")
        XCTAssertTrue(text("パスワードを入力").waitForExistence(timeout: 5))
        shot("b9-passcode-ask")
        code("1234")
        XCTAssertTrue(app.descendants(matching: .any)["message-text"].firstMatch.waitForExistence(timeout: 10))
        app.navigationBars.buttons.firstMatch.tap()
        XCTAssertTrue(row("旅行の計画").waitForExistence(timeout: 5))
        row("旅行の計画").tap()
        XCTAssertTrue(app.descendants(matching: .any)["message-text"].firstMatch.waitForExistence(timeout: 5))
        app.swipeDown()
        shot("b10-photo-room")
    }

    /// まとめて送った写真、大きく見る画面
    func testPhotos() {
        launch()
        XCTAssertTrue(row("旅行の計画").waitForExistence(timeout: 30))
        row("旅行の計画").tap()
        XCTAssertTrue(app.descendants(matching: .any)["message-text"].firstMatch.waitForExistence(timeout: 5))
        let photo = app.buttons["photo"].firstMatch
        reveal(photo)
        shot("80-album")
        photo.tap()
        XCTAssertTrue(app.buttons["保存"].waitForExistence(timeout: 5))
        shot("81-viewer")
        // いちばん新しい写真なので、右へ払って前の写真へ。次がない左へ払うと、閉じる
        app.swipeRight()
        shot("82-viewer-next")
        XCTAssertTrue(app.buttons["保存"].exists)
        let middle = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        middle.doubleTap()
        shot("83-viewer-zoomed")
        middle.doubleTap()
        Thread.sleep(forTimeInterval: 1)
        // 少しだけ動かすと戻り、大きく払うと閉じる
        middle.press(forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.55, dy: 0.56)), withVelocity: .slow, thenHoldForDuration: 0.3)
        XCTAssertTrue(app.buttons["保存"].waitForExistence(timeout: 5))
        middle.press(forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.3, dy: 0.85)))
        XCTAssertTrue(app.buttons["保存"].waitForNonExistence(timeout: 5))
        shot("84-viewer-closed")
        reveal(photo)
        photo.tap()
        XCTAssertTrue(app.buttons["返信"].waitForExistence(timeout: 5))
        app.buttons["返信"].firstMatch.tap()
        XCTAssertTrue(app.buttons["返信をやめる"].waitForExistence(timeout: 5))
        shot("85-viewer-reply")
        app.buttons["返信をやめる"].firstMatch.tap()

        app.buttons["その他"].firstMatch.tap()
        app.buttons["写真とファイル"].firstMatch.tap()
        XCTAssertTrue(app.buttons["閉じる"].waitForExistence(timeout: 5))
        shot("86-files")
        app.buttons.matching(identifier: "photo").allElementsBoundByIndex.last(where: \.isHittable)?.tap()
        XCTAssertTrue(app.buttons["保存"].waitForExistence(timeout: 5))
        shot("87-files-viewer")
        app.buttons["閉じる"].firstMatch.tap()
        XCTAssertTrue(app.buttons["保存"].waitForNonExistence(timeout: 5))
    }

    func testSwipe() {
        for mode in 0...3 {
            for start in [0.005, 0.03, 0.3] {
                launch("-gate", "\(mode)")
                XCTAssertTrue(row("ちょいメモ").waitForExistence(timeout: 30))
                row("ちょいメモ").tap()
                _ = app.descendants(matching: .any)["message-text"].firstMatch.waitForExistence(timeout: 8)
                Thread.sleep(forTimeInterval: 1.5)
                app.coordinate(withNormalizedOffset: CGVector(dx: start, dy: 0.35))
                    .press(forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.95, dy: 0.35)), withVelocity: .default, thenHoldForDuration: 0)
                let isBack = app.buttons["アルバム"].waitForExistence(timeout: 3)
                print("LOW swipe mode=\(mode) start=\(start) back=\(isBack)")
                shot("s-\(mode)-\(start)")
            }
        }
    }

    /// 全部のルームからの検索、アルバム、紐付けの解除
    func testFind() {
        launch()
        XCTAssertTrue(row("メイン").waitForExistence(timeout: 30))
        let field = app.descendants(matching: .any)["message-text"].firstMatch
        // ルームは、タブバーの上に重なる
        row("ちょいメモ").tap()
        XCTAssertTrue(field.waitForExistence(timeout: 8))
        XCTAssertTrue(app.buttons["アルバム"].waitForNonExistence(timeout: 5))
        // 「https://」がなくても、リンクになる
        XCTAssertTrue(app.descendants(matching: .any)["link-card"].firstMatch.waitForExistence(timeout: 5))
        shot("c0-link-icon")
        // キーボードを出したまま戻っても、タブバーは元の場所にある
        field.tap()
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 5))
        app.navigationBars.buttons.firstMatch.tap()
        XCTAssertTrue(app.buttons["アルバム"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.keyboards.firstMatch.waitForNonExistence(timeout: 5))
        XCTAssertGreaterThan(app.buttons["アルバム"].frame.minY, app.frame.height - 120)
        shot("c0-back-home")
        // 指で途中まで戻すと、ルームの下にタブバーが見える
        row("ちょいメモ").tap()
        XCTAssertTrue(field.waitForExistence(timeout: 8))
        Thread.sleep(forTimeInterval: 1)
        let edge = app.coordinate(withNormalizedOffset: CGVector(dx: 0.005, dy: 0.4))
        edge.press(forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.9, dy: 0.4)), withVelocity: .slow, thenHoldForDuration: 0.3)
        XCTAssertTrue(app.buttons["アルバム"].waitForExistence(timeout: 5))
        // 途中でやめると、ルームに残る。真ん中から払っても戻れる
        row("ちょいメモ").tap()
        XCTAssertTrue(field.waitForExistence(timeout: 8))
        Thread.sleep(forTimeInterval: 1)
        edge.press(forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.25, dy: 0.4)), withVelocity: .slow, thenHoldForDuration: 0.5)
        Thread.sleep(forTimeInterval: 1)
        XCTAssertTrue(field.isHittable)
        shot("c0-stay")
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.3, dy: 0.35))
            .press(forDuration: 0.03, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.95, dy: 0.35)), withVelocity: .default, thenHoldForDuration: 0)
        XCTAssertTrue(app.buttons["アルバム"].waitForExistence(timeout: 5))
        XCTAssertTrue(field.waitForNonExistence(timeout: 5))

        app.buttons["検索"].firstMatch.tap()
        let search = app.searchFields.firstMatch
        XCTAssertTrue(search.waitForExistence(timeout: 5))
        shot("c1-search-empty")
        if app.keyboards.count == 0 { search.tap() }
        search.typeText("ffui")
        let hit = app.buttons.matching(NSPredicate(format: "label CONTAINS 'ここ行きたい'")).firstMatch
        XCTAssertTrue(hit.waitForExistence(timeout: 5))
        XCTAssertTrue(text("@旅行の計画").exists)
        shot("c1-search")
        app.buttons["ロック中のルームも見る"].firstMatch.tap()
        XCTAssertTrue(app.buttons["ロック中のルームも見る"].waitForNonExistence(timeout: 5))
        // 押すと、そのルームのその場所へ移る
        hit.tap()
        XCTAssertTrue(field.waitForExistence(timeout: 8))
        let card = app.descendants(matching: .any)["link-card"].firstMatch
        XCTAssertTrue(card.waitForExistence(timeout: 5))
        Thread.sleep(forTimeInterval: 1.5)
        shot("c2-found")
        // 検索から移ったときに、ルーム名が二重に出たことがある
        let titles = app.navigationBars.descendants(matching: .any).matching(NSPredicate(format: "label == '旅行の計画'")), found = titles.count
        XCTAssertTrue(card.isHittable)
        app.navigationBars.buttons.firstMatch.tap()

        // 戻ると、見つかったものがそのまま残っている
        XCTAssertTrue(hit.waitForExistence(timeout: 5))
        shot("c2-back")
        // 検索を閉じると、前のタブに戻る
        for name in ["閉じる", "キャンセル", "ホーム"] where !app.buttons["アルバム"].exists {
            if app.buttons[name].firstMatch.exists { app.buttons[name].firstMatch.tap() }
            _ = app.buttons["アルバム"].waitForExistence(timeout: 2)
        }
        XCTAssertTrue(app.buttons["アルバム"].waitForExistence(timeout: 5))
        app.buttons["アルバム"].firstMatch.tap()
        let photo = app.buttons.matching(identifier: "photo").firstMatch
        XCTAssertTrue(photo.waitForExistence(timeout: 5))
        shot("c3-album")
        photo.tap()
        XCTAssertTrue(app.buttons["トークで見る"].waitForExistence(timeout: 5))
        shot("c4-album-viewer")
        app.buttons["トークで見る"].firstMatch.tap()
        XCTAssertTrue(field.waitForExistence(timeout: 8))
        Thread.sleep(forTimeInterval: 1.5)
        shot("c5-album-talk")
        XCTAssertEqual(found, titles.count)
        app.navigationBars.buttons.firstMatch.tap()
        // 戻ると、アルバムのまま
        XCTAssertTrue(photo.waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["ホーム"].waitForExistence(timeout: 5))
        app.buttons["ホーム"].firstMatch.tap()

        XCTAssertTrue(app.buttons["設定"].waitForExistence(timeout: 5))
        app.buttons["設定"].firstMatch.tap()
        XCTAssertTrue(app.buttons["紐付けを解除"].waitForExistence(timeout: 5))
        shot("c6-partner")
        app.buttons["紐付けを解除"].firstMatch.tap()
        XCTAssertTrue(app.alerts.buttons["解除"].waitForExistence(timeout: 5))
        shot("c7-leave")
        app.alerts.buttons["キャンセル"].tap()
    }

    /// 記念日、テーマ、フォント
    func testDatesAndLook() {
        launch("-fonts", "http://127.0.0.1:8787")
        XCTAssertTrue(row("メイン").waitForExistence(timeout: 30))
        app.buttons["記念日"].firstMatch.tap()
        XCTAssertTrue(text("11ヶ月").waitForExistence(timeout: 5))
        shot("70-dates")
        app.buttons["追加"].firstMatch.tap()
        let name = app.textFields["記念日の名前"]
        XCTAssertTrue(name.waitForExistence(timeout: 5))
        name.tap()
        name.typeText("party")
        shot("71-date-editor")
        app.buttons["保存"].firstMatch.tap()
        XCTAssertTrue(text("party").waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["保存"].waitForNonExistence(timeout: 5))
        app.descendants(matching: .any)["start-day"].firstMatch.tap()
        shot("72-start")
        app.buttons["保存"].firstMatch.tap()
        XCTAssertTrue(app.buttons["保存"].waitForNonExistence(timeout: 5))
        app.buttons["もっと見る"].firstMatch.tap()
        XCTAssertTrue(app.buttons["もっと見る"].waitForNonExistence(timeout: 5))
        XCTAssertTrue(text("1周年").waitForExistence(timeout: 5))
        shot("70-dates-more")
        // 次に来るものが、いちばん上に見えている
        let next = text("11ヶ月")
        XCTAssertTrue(next.exists)
        XCTAssertLessThan(next.frame.midY, app.frame.height * 0.35)
        app.swipeDown()
        XCTAssertTrue(text("日前").waitForExistence(timeout: 5))
        shot("70-dates-passed")
        app.navigationBars["記念日"].buttons.firstMatch.tap()
        XCTAssertTrue(app.buttons["もっと見る"].waitForExistence(timeout: 5))
        app.buttons["閉じる"].firstMatch.tap()

        app.buttons["設定"].firstMatch.tap()
        XCTAssertTrue(text("テーマ").waitForExistence(timeout: 5))
        text("テーマ").tap()
        XCTAssertTrue(app.buttons["夜桜"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["フォレスト"].isSelected)
        shot("73-themes-first")
        app.buttons["さくら"].tap()
        XCTAssertTrue(app.buttons["さくら"].isSelected)
        shot("73-themes-light")
        app.buttons["夜桜"].tap()
        XCTAssertTrue(app.buttons["夜桜"].isSelected)
        XCTAssertFalse(app.buttons["さくら"].isSelected)
        shot("73-themes")
        app.navigationBars["テーマ"].buttons.firstMatch.tap()
        XCTAssertTrue(text("フォント").waitForExistence(timeout: 5))
        text("フォント").tap()
        XCTAssertTrue(app.buttons["油性マジック"].waitForExistence(timeout: 5))
        app.buttons["油性マジック"].tap()
        let chosen = expectation(for: NSPredicate(format: "isSelected == true"), evaluatedWith: app.buttons["油性マジック"])
        wait(for: [chosen], timeout: 15)
        shot("74-fonts")
        app.navigationBars["フォント"].buttons.firstMatch.tap()
        app.buttons["閉じる"].firstMatch.tap()
        XCTAssertTrue(row("メイン").waitForExistence(timeout: 5))
        shot("75-home-dark")
        row("旅行の計画").tap()
        shot("76-room-dark")
    }

    func testNoteAndStatus() {
        launch()
        let note = app.descendants(matching: .any)["my-note"].firstMatch
        XCTAssertTrue(note.waitForExistence(timeout: 30))
        note.tap()
        XCTAssertTrue(app.buttons["つぶやく"].waitForExistence(timeout: 5))
        shot("30-note")
        // 吹き出しを長押しすると、絵文字を選べる
        app.descendants(matching: .any)["note-text"].firstMatch.press(forDuration: 1)
        XCTAssertTrue(app.buttons["😀"].waitForExistence(timeout: 5))
        shot("30-note-emoji")
        app.buttons["😀"].firstMatch.tap()
        XCTAssertTrue(app.buttons["つぶやく"].waitForExistence(timeout: 5))
        shot("30-note-picked")
        app.buttons["つぶやきを消す"].firstMatch.tap()
        XCTAssertTrue(app.buttons["つぶやきを消す"].waitForNonExistence(timeout: 5))
        shot("31-note-empty")

        app.buttons["移動"].firstMatch.tap()
        XCTAssertTrue(app.buttons["移動"].firstMatch.wait(for: \.isSelected, toEqual: true, timeout: 5))
        shot("32-status")
        // ライブアクティビティの終了ボタンで、アプリ側の状況も終わる
        XCUIDevice.shared.press(.home)
        Thread.sleep(forTimeInterval: 2)
        shot("33-island")
        // シミュレータでは、出てくるまで時間がかかることがある
        for _ in 0..<4 {
            Thread.sleep(forTimeInterval: 4)
            springboard.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.035)).press(forDuration: 1.3)
            if springboard.buttons["終了"].waitForExistence(timeout: 8) { break }
        }
        XCTAssertTrue(springboard.buttons["終了"].exists)
        // シミュレータでは、中身が描かれるまで時間がかかる
        Thread.sleep(forTimeInterval: 8)
        shot("34-island-open")
        springboard.buttons["終了"].firstMatch.tap()
        Thread.sleep(forTimeInterval: 5)
        shot("35-island-ended")
        app.activate()
        XCTAssertTrue(app.buttons["移動"].firstMatch.wait(for: \.isSelected, toEqual: false, timeout: 10))
    }

    /// 手元のサーバーで、紐付けからトークまで通す。相手の操作は、ここから直接送る
    func testPair() throws {
        let server = "http://127.0.0.1:8787"
        launch("-server", server)
        let name = app.textFields["あなたの名前"]
        XCTAssertTrue(name.waitForExistence(timeout: 30))
        shot("40-start")
        name.tap()
        name.typeText("gen\n")
        app.buttons["相手を招待"].firstMatch.tap()
        XCTAssertTrue(app.buttons["招待する"].waitForExistence(timeout: 15))
        shot("41-alone")
        app.buttons["招待する"].firstMatch.tap()
        let code = app.descendants(matching: .any)["invite-code"].firstMatch
        XCTAssertTrue(code.waitForExistence(timeout: 10))
        shot("42-invite")

        func call(_ path: String, token: String? = nil, _ body: [String: Any]) throws -> [String: Any] {
            var request = URLRequest(url: URL(string: "\(server)/\(path)")!)
            request.httpMethod = "POST"
            request.httpBody = try JSONSerialization.data(withJSONObject: body)
            if let token { request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization") }
            var result: Result<Data, Error> = .success(Data())
            let done = expectation(description: path)
            URLSession.shared.dataTask(with: request) { data, response, error in
                let status = (response as? HTTPURLResponse)?.statusCode ?? 0
                result = status == 200 ? .success(data ?? Data()) : .failure(error ?? NSError(domain: path, code: status))
                done.fulfill()
            }.resume()
            wait(for: [done], timeout: 20)
            return try XCTUnwrap(JSONSerialization.jsonObject(with: result.get()) as? [String: Any])
        }
        func op(_ type: String, _ fields: [String: Any]) -> [String: Any] {
            fields.merging(["op": UUID().uuidString, "t": type]) { a, _ in a }
        }

        let invite = code.label.replacingOccurrences(of: "-", with: "")
        let token = try call("join", ["invite": invite, "me": ["name": "心", "icon": "cat", "tint": "sand"]])["token"] as? String
        // 相手が入ると、招待のシートは自分で閉じる
        XCTAssertTrue(code.waitForNonExistence(timeout: 15))
        let state = try call("sync", token: token, ["since": 0, "ops": [op("note", ["text": "紅白どっち勝ったん", "emoji": "🎍"])]])
        let rooms = state["rooms"] as? [[String: Any]] ?? []
        let main = rooms.first { $0["name"] as? String == "メイン" }?["id"] as? String ?? ""
        _ = try call("sync", token: token, ["since": 0, "ops": [op("send", ["id": UUID().uuidString, "room": main, "text": "とどいた？"])]])
        XCTAssertTrue(text("とどいた？").waitForExistence(timeout: 15))
        shot("43-received")

        row("メイン").tap()
        let field = app.descendants(matching: .any)["message-text"].firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        // 相手が打ち始めると、「…」が出る
        var live = URLRequest(url: URL(string: "ws://127.0.0.1:8787/socket")!)
        live.setValue("Bearer \(token ?? "")", forHTTPHeaderField: "Authorization")
        let socket = URLSession.shared.webSocketTask(with: live)
        socket.resume()
        socket.send(.string("{\"typing\":\"\(main)\",\"isOn\":true}")) { _ in }
        XCTAssertTrue(app.descendants(matching: .any)["入力中"].firstMatch.waitForExistence(timeout: 8))
        shot("43-typing")
        socket.send(.string("{\"typing\":\"\(main)\",\"isOn\":false}")) { _ in }
        XCTAssertTrue(app.descendants(matching: .any)["入力中"].firstMatch.waitForNonExistence(timeout: 8))
        socket.cancel()
        field.tap()
        field.typeText("yes")
        app.buttons["送信"].firstMatch.tap()
        Thread.sleep(forTimeInterval: 2)
        let now = try call("sync", token: token, ["since": 0, "ops": []])
        let messages = now["messages"] as? [[String: Any]] ?? []
        XCTAssertEqual(messages.compactMap { $0["text"] as? String }, ["とどいた？", "yes"])
        XCTAssertEqual((now["reads"] as? [[String: Any]])?.first?["read"] as? Int, messages.first?["seq"] as? Int)
        _ = try call("sync", token: token, ["since": 0, "ops": [op("read", ["room": main, "seq": messages.last?["seq"] ?? 0])]])
        XCTAssertTrue(text("既読").waitForExistence(timeout: 10))
        shot("44-read")

        // 紐付けを解除すると、始めの画面に戻る。相手には、抜けたことが伝わる
        app.navigationBars.buttons.firstMatch.tap()
        XCTAssertTrue(app.buttons["設定"].waitForExistence(timeout: 5))
        app.buttons["設定"].firstMatch.tap()
        XCTAssertTrue(app.buttons["紐付けを解除"].waitForExistence(timeout: 5))
        app.buttons["紐付けを解除"].firstMatch.tap()
        XCTAssertTrue(app.alerts.buttons["解除"].waitForExistence(timeout: 5))
        app.alerts.buttons["解除"].tap()
        XCTAssertTrue(name.waitForExistence(timeout: 15))
        shot("45-left")
        let after = try call("sync", token: token, ["since": 0, "ops": []])
        XCTAssertEqual((after["members"] as? [[String: Any]])?.first { $0["id"] as? String == "1" }?["gone"] as? Bool, true)
        XCTAssertEqual((after["messages"] as? [[String: Any]])?.count, 2)
    }
}
