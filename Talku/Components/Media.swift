import AVFoundation
import MapKit
import SwiftUI

/// 吹き出しに入れない中身。写真、スタンプ、場所
struct MediaView: View {
    let line: Line
    let talk: Talk

    var body: some View {
        switch line.kind {
        case .image:
            PhotoTile(line: line, spots: talk.spots, size: fitted) { talk.open(line) }
        case .sticker:
            StickerView(icon: line.data.icon, tint: line.data.tint, key: line.data.key).frame(width: 124, height: 124).accessibilityElement().accessibilityLabel("スタンプ")
        default:
            PlaceView(line: line)
        }
    }

    /// 縦横の比を保って、大きすぎない枠に収める
    private var fitted: CGSize {
        let width = max(1, line.data.width ?? 1), height = max(1, line.data.height ?? 1)
        let scale = min(230 / width, 300 / height)
        return CGSize(width: max(90, width * scale), height: max(90, height * scale))
    }
}

/// サーバーに置いた画像。届くまでは何も出さない
struct FileImage: View {
    let key: String
    let maxPixel: CGFloat
    @State private var loaded: UIImage?

    var body: some View {
        Group {
            if let image = loaded ?? Files.cached(key, maxPixel) {
                Image(uiImage: image).resizable()
            } else {
                Color.clear
            }
        }
        .task(id: key) { loaded = await Files.image(key, maxPixel: maxPixel) }
    }
}

struct StickerView: View {
    var icon: String?
    var tint: String?
    var key: String?

    var body: some View {
        if let key {
            FileImage(key: key, maxPixel: 512).scaledToFit()
        } else {
            GeometryReader { geo in
                QIcon(name: icon ?? "heart", style: .duotone, size: min(geo.size.width, geo.size.height) * 0.86)
                    .foregroundStyle((Tint(rawValue: tint ?? "") ?? .brand).color)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
    }
}

struct FileView: View {
    let line: Line
    let talk: Talk

    var body: some View {
        Button { talk.open(line) } label: {
            HStack(spacing: 10) {
                QIcon(name: "file", style: .fill, size: 26)
                VStack(alignment: .leading, spacing: 1) {
                    Text(line.data.name ?? "ファイル").font(.ui(.subheadline, .semibold)).lineLimit(2).multilineTextAlignment(.leading)
                    if let size = line.data.size { Text(Int64(size).formatted(.byteCount(style: .file))).font(.ui(.caption)).opacity(0.75) }
                }
            }
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
    }
}

struct VoiceView: View {
    let line: Line
    let isOnColor: Bool
    private let voice = Voice.shared

    var body: some View {
        let isCurrent = voice.key == line.data.key, seconds = line.data.seconds ?? 0
        Button { if let key = line.data.key { voice.toggle(key) } } label: {
            HStack(spacing: 10) {
                QIcon(name: isCurrent && voice.isPlaying ? "pause" : "play", style: .fill, size: 24)
                Capsule()
                    .fill(isOnColor ? Color.bubbleText.opacity(0.35) : Color.primary.opacity(0.18))
                    .frame(width: 110, height: 4)
                    .overlay(alignment: .leading) {
                        Capsule().fill(isOnColor ? Color.bubbleText : Color.brand).frame(width: 110 * (isCurrent ? voice.progress : 0), height: 4)
                    }
                Text(Self.time(isCurrent ? seconds * (1 - voice.progress) : seconds)).font(.ui(.subheadline).monospacedDigit())
            }
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("ボイスメッセージ \(Int(seconds.rounded()))秒")
    }

    static func time(_ seconds: Double) -> String {
        let whole = Int(seconds.rounded())
        return String(format: "%d:%02d", whole / 60, whole % 60)
    }
}

private struct PlaceView: View {
    let line: Line
    /// 長押しのメニューでも、描き直さずに同じ絵を出す
    private static let maps = NSCache<NSString, UIImage>()
    @State private var loaded: UIImage?
    @Environment(\.colorScheme) private var scheme

    private static let size = CGSize(width: 230, height: 140)
    private var mapKey: NSString { "\(point.latitude) \(point.longitude) \(scheme == .dark)" as NSString }
    private var map: UIImage? { Self.maps.object(forKey: mapKey) ?? loaded }
    private var point: CLLocationCoordinate2D { CLLocationCoordinate2D(latitude: line.data.lat ?? 0, longitude: line.data.lng ?? 0) }

    var body: some View {
        Button {
            let item = MKMapItem(location: CLLocation(latitude: point.latitude, longitude: point.longitude), address: nil)
            item.name = line.data.name ?? "場所"
            item.openInMaps()
        } label: {
            VStack(alignment: .leading, spacing: 0) {
                ZStack {
                    if let map { Image(uiImage: map).resizable().scaledToFill() }
                    QIcon(name: "map-pin", style: .fill, size: 34).foregroundStyle(Color.brand).offset(y: -15)
                }
                .frame(width: Self.size.width, height: Self.size.height)
                .clipped()
                if let name = line.data.name {
                    Text(name).font(.ui(.subheadline, .semibold)).lineLimit(2).multilineTextAlignment(.leading).padding(.horizontal, 12).padding(.vertical, 9)
                }
            }
            .frame(width: Self.size.width, alignment: .leading)
            .foregroundStyle(Color.partnerBubbleText)
            .background(Color.partnerBubble)
            .clipShape(.rect(cornerRadius: 18))
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("場所 \(line.data.name ?? "")")
        .task(id: scheme) {
            if Self.maps.object(forKey: mapKey) != nil { return }
            let options = MKMapSnapshotter.Options()
            options.region = MKCoordinateRegion(center: point, latitudinalMeters: 500, longitudinalMeters: 500)
            options.size = Self.size
            options.traitCollection = UITraitCollection(userInterfaceStyle: scheme == .dark ? .dark : .light)
            guard let image = try? await MKMapSnapshotter(options: options).start().image else { return }
            Self.maps.setObject(image, forKey: mapKey)
            loaded = image
        }
    }
}

// MARK: 声

/// ボイスメッセージの再生。一度に1つだけ
@MainActor @Observable
final class Voice {
    static let shared = Voice()

    private(set) var key: String?
    private(set) var isPlaying = false
    private(set) var progress = 0.0
    @ObservationIgnored private var player: AVAudioPlayer?
    @ObservationIgnored private var ticking: Task<Void, Never>?

    func toggle(_ key: String) {
        if self.key == key, let player {
            if player.isPlaying {
                player.pause()
                isPlaying = false
            } else { play() }
            return
        }
        stop()
        self.key = key
        Task {
            guard let url = await Files.load(key), self.key == key, let data = try? Data(contentsOf: url) else { return }
            player = try? AVAudioPlayer(data: data, fileTypeHint: AVFileType.m4a.rawValue)
            play()
        }
    }

    func stop() {
        ticking?.cancel()
        player?.stop()
        player = nil
        key = nil
        isPlaying = false
        progress = 0
    }

    private func play() {
        guard let player else { return }
        try? AVAudioSession.sharedInstance().setCategory(.playback)
        try? AVAudioSession.sharedInstance().setActive(true)
        isPlaying = player.play()
        ticking?.cancel()
        ticking = Task {
            while !Task.isCancelled, player.isPlaying {
                progress = player.duration > 0 ? player.currentTime / player.duration : 0
                try? await Task.sleep(for: .milliseconds(50))
            }
            guard !Task.isCancelled, isPlaying else { return }
            stop()
            try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        }
    }
}

/// ボイスメッセージの録音
@MainActor @Observable
final class Recorder {
    private static let limit: TimeInterval = 10 * 60

    private(set) var startedAt: Date?
    @ObservationIgnored private var recorder: AVAudioRecorder?
    private var url: URL { URL.temporaryDirectory.appending(path: "voice.m4a") }

    var isOn: Bool { startedAt != nil }

    func begin() async {
        guard await AVAudioApplication.requestRecordPermission() else {
            Store.shared.notice = "「設定」でTalkuのマイクをオンにすると、ボイスメッセージを録れます。"
            return
        }
        Voice.shared.stop()
        do {
            try AVAudioSession.sharedInstance().setCategory(.playAndRecord, mode: .default, options: .defaultToSpeaker)
            try AVAudioSession.sharedInstance().setActive(true)
            let recorder = try AVAudioRecorder(url: url, settings: [
                AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: 44_100, AVNumberOfChannelsKey: 1, AVEncoderBitRateKey: 64_000,
            ])
            guard recorder.record(forDuration: Self.limit) else { throw CocoaError(.fileWriteUnknown) }
            self.recorder = recorder
            withAnimation(.snappy) { startedAt = Date() }
        } catch {
            Store.shared.notice = "録音を始められませんでした。"
        }
    }

    /// 録れたものと、その長さ。短すぎるときは nil
    func finish() -> (data: Data, seconds: Double)? {
        guard let startedAt else { return nil }
        let seconds = min(Date().timeIntervalSince(startedAt), Self.limit)
        recorder?.stop()
        let data = try? Data(contentsOf: url)
        cancel()
        guard let data, seconds >= 0.5 else { return nil }
        return (data, seconds)
    }

    func cancel() {
        recorder?.stop()
        recorder = nil
        try? FileManager.default.removeItem(at: url)
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        withAnimation(.snappy) { startedAt = nil }
    }
}

// MARK: 選ぶ画面

struct CameraPicker: UIViewControllerRepresentable {
    let done: (UIImage?) -> Void

    final class Coordinator: NSObject, UIImagePickerControllerDelegate, UINavigationControllerDelegate {
        let done: (UIImage?) -> Void

        init(done: @escaping (UIImage?) -> Void) { self.done = done }

        func imagePickerController(_ picker: UIImagePickerController, didFinishPickingMediaWithInfo info: [UIImagePickerController.InfoKey: Any]) {
            done(info[.originalImage] as? UIImage)
        }

        func imagePickerControllerDidCancel(_ picker: UIImagePickerController) { done(nil) }
    }

    func makeCoordinator() -> Coordinator { Coordinator(done: done) }

    func makeUIViewController(context: Context) -> UIImagePickerController {
        let picker = UIImagePickerController()
        picker.sourceType = .camera
        picker.delegate = context.coordinator
        return picker
    }

    func updateUIViewController(_ picker: UIImagePickerController, context: Context) {}
}

/// ファイルを選ぶ。元の場所は、署名のしかたによって読めないことがあるので、写しを受け取る
struct FilePicker: UIViewControllerRepresentable {
    let done: (URL) -> Void

    final class Coordinator: NSObject, UIDocumentPickerDelegate {
        let done: (URL) -> Void

        init(done: @escaping (URL) -> Void) { self.done = done }

        func documentPicker(_ picker: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) { urls.forEach(done) }
    }

    func makeCoordinator() -> Coordinator { Coordinator(done: done) }

    func makeUIViewController(context: Context) -> UIDocumentPickerViewController {
        let picker = UIDocumentPickerViewController(forOpeningContentTypes: [.item], asCopy: true)
        picker.allowsMultipleSelection = true
        picker.delegate = context.coordinator
        return picker
    }

    func updateUIViewController(_ picker: UIDocumentPickerViewController, context: Context) {}
}

/// 地図の真ん中を、送る場所にする
struct PlaceSheet: View {
    let send: (MessageData) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var position = MapCameraPosition.userLocation(fallback: .region(MKCoordinateRegion(
        center: CLLocationCoordinate2D(latitude: 35.6812, longitude: 139.7671), latitudinalMeters: 1500, longitudinalMeters: 1500)))
    @State private var center: CLLocationCoordinate2D?
    @State private var isWorking = false
    @State private var manager = CLLocationManager()

    var body: some View {
        NavigationStack {
            Map(position: $position) { UserAnnotation() }
                .onMapCameraChange { center = $0.region.center }
                .mapControls { MapUserLocationButton() }
                .overlay { QIcon(name: "map-pin", style: .fill, size: 46).foregroundStyle(Color.brand).offset(y: -20).allowsHitTesting(false) }
                .clipShape(.rect(cornerRadius: 24))
                .padding(.horizontal, 16)
                .padding(.bottom, 12)
                .tint(Color.brand)
                .navigationTitle("場所")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    CloseButton { dismiss() }
                    ToolbarItem(placement: .topBarTrailing) { ConfirmButton(title: "送信", action: pick).disabled(center == nil || isWorking) }
                }
        }
        .tint(Color.primary)
        .presentationDetents([.medium, .large])
        .presentationBackground(Color.page)
        .onAppear { manager.requestWhenInUseAuthorization() }
    }

    private func pick() {
        guard let center else { return }
        isWorking = true
        Task {
            let request = MKReverseGeocodingRequest(location: CLLocation(latitude: center.latitude, longitude: center.longitude))
            let name = try? await request?.mapItems.first?.name
            send(MessageData(name: name, lat: center.latitude, lng: center.longitude))
            dismiss()
        }
    }
}
