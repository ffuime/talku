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

    func testHome() {
        launch()
        XCTAssertTrue(row("メイン").waitForExistence(timeout: 30))
        shot("01-home")

        // 左へ払うと編集・非表示・削除
        drag(row("ちょいメモ"), from: 0.7, to: 0.35)
        XCTAssertTrue(app.buttons["削除"].waitForExistence(timeout: 5))
        shot("02-swipe-left")
        app.buttons["編集"].firstMatch.tap()
        XCTAssertTrue(app.buttons["保存"].waitForExistence(timeout: 5))
        shot("03-editor")
        app.buttons["閉じる"].firstMatch.tap()
        XCTAssertTrue(app.buttons["保存"].waitForNonExistence(timeout: 5))

        // 右へ払うと既読・ピン留め
        drag(row("ちょいメモ"), from: 0.25, to: 0.6)
        XCTAssertTrue(app.buttons["既読"].waitForExistence(timeout: 5))
        shot("04-swipe-right")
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
        text("非表示のルーム").tap()
        XCTAssertTrue(app.buttons["表示する"].firstMatch.waitForExistence(timeout: 5))
        app.buttons["表示する"].firstMatch.tap()
        shot("09-hidden")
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
        field.typeText("good\nmorning")
        shot("22-typing")
        app.buttons["送信"].firstMatch.tap()
        XCTAssertTrue(text("morning").waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["送信"].waitForNonExistence(timeout: 5))
        shot("23-sent")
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

    func testNoteAndStatus() {
        launch()
        let note = app.descendants(matching: .any)["my-note"].firstMatch
        XCTAssertTrue(note.waitForExistence(timeout: 30))
        note.tap()
        XCTAssertTrue(app.buttons["つぶやく"].waitForExistence(timeout: 5))
        shot("30-note")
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
        springboard.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.035)).press(forDuration: 1.3)
        shot("34-island-open")
        XCTAssertTrue(springboard.buttons["終了"].waitForExistence(timeout: 8))
        springboard.buttons["終了"].firstMatch.tap()
        Thread.sleep(forTimeInterval: 3)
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
    }
}
