import AVFoundation
import SwiftUI

/// Review before mining: a real waveform with start and end handles dragged directly on it.
struct ClipEditor: View {
    @Environment(ImmersionController.self) private var immersion
    @State private var request: ReviewRequest
    private let original: ReviewRequest
    @State private var peaks: [Float] = []
    @State private var span: ClosedRange<Double>
    @State private var zoom = 1.0
    @State private var frame: UIImage?
    @State private var player: AVAudioPlayer?
    @State private var previewTask: Task<Void, Never>?
    @State private var message: String?

    init(request: ReviewRequest) {
        _request = State(initialValue: request)
        original = request
        _span = State(initialValue: max(0, request.start - 6)...(request.end + 6))
    }

    private var visible: ClosedRange<Double> {
        let middle = (request.start + request.end) / 2
        let half = (span.upperBound - span.lowerBound) / 2 / zoom
        let width = max(half * 2, request.end - request.start + 0.5)
        let lower = min(max(span.lowerBound, middle - width / 2), max(span.lowerBound, span.upperBound - width))
        return lower...(lower + width)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("Sentence audio") {
                    if request.audio == nil {
                        Text("No audio is available for this video.").foregroundStyle(.secondary)
                    } else {
                        waveform.frame(height: 110)
                        HStack {
                            Text(String(format: "%.2f s", request.end - request.start)).monospacedDigit()
                            Spacer()
                            Button("Zoom out", systemImage: "minus.magnifyingglass") { zoom = max(1, zoom / 1.6) }
                            Button("Zoom in", systemImage: "plus.magnifyingglass") { zoom = min(6, zoom * 1.6) }
                            Button("Play selection", systemImage: "play.fill") { preview() }
                        }
                        .labelStyle(.iconOnly).buttonStyle(.borderless)
                    }
                }
                Section("Sentence") {
                    TextField("Sentence", text: $request.sentence, axis: .vertical)
                    Button("Add previous subtitle") { extend(-1) }
                    Button("Add next subtitle") { extend(1) }
                }
                Section("Screenshot") {
                    if let frame {
                        Image(uiImage: frame).resizable().scaledToFit().frame(maxHeight: 220)
                    }
                    HStack {
                        Button("Earlier frame", systemImage: "backward.frame") { move(-0.25) }
                        Spacer()
                        Text(TranscriptPanel.time(request.frameTime)).monospacedDigit()
                        Spacer()
                        Button("Later frame", systemImage: "forward.frame") { move(0.25) }
                    }
                    .labelStyle(.iconOnly).buttonStyle(.borderless)
                }
                Button("Reset") {
                    request = original
                    zoom = 1
                }
                if let message { Text(message).foregroundStyle(.secondary) }
            }
            .navigationTitle("Review card")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Use automatic") { finish(nil) } }
                ToolbarItem(placement: .confirmationAction) { Button("Done") { finish(request) } }
            }
            .task { await load() }
            .task(id: request.frameTime) {
                try? await Task.sleep(for: .milliseconds(200))
                if !Task.isCancelled, let image = await immersion.frame(at: request.frameTime) { frame = image }
            }
            .onDisappear { stopPreview() }
        }
        .interactiveDismissDisabled()
    }

    private var waveform: some View {
        GeometryReader { geometry in
            let width = geometry.size.width
            let range = visible
            let scale = width / (range.upperBound - range.lowerBound)
            let startX = (request.start - range.lowerBound) * scale
            let endX = (request.end - range.lowerBound) * scale
            ZStack(alignment: .leading) {
                Canvas { context, size in
                    guard !peaks.isEmpty else { return }
                    let perSecond = Double(peaks.count) / (span.upperBound - span.lowerBound)
                    let top = max(peaks.max() ?? 1, 0.01)
                    for x in stride(from: 0.0, to: size.width, by: 3) {
                        let time = range.lowerBound + x / scale
                        let index = Int((time - span.lowerBound) * perSecond)
                        guard peaks.indices.contains(index) else { continue }
                        let height = max(2, Double(peaks[index] / top) * size.height)
                        let selected = time >= request.start && time <= request.end
                        context.fill(Path(CGRect(x: x, y: (size.height - height) / 2, width: 2, height: height)),
                                     with: .color(selected ? .accentColor : .gray.opacity(0.5)))
                    }
                }
                handle(x: startX, height: geometry.size.height) { x in
                    request.start = min(max(span.lowerBound, range.lowerBound + x / scale), request.end - 0.2)
                }
                handle(x: endX, height: geometry.size.height) { x in
                    request.end = max(min(span.upperBound, range.lowerBound + x / scale), request.start + 0.2)
                }
            }
            .coordinateSpace(.named("waveform"))
        }
    }

    private func handle(x: CGFloat, height: CGFloat, move: @escaping (CGFloat) -> Void) -> some View {
        Capsule()
            .fill(.yellow)
            .frame(width: 5, height: height)
            .frame(width: 36)
            .contentShape(Rectangle())
            .position(x: x, y: height / 2)
            .gesture(DragGesture(minimumDistance: 0, coordinateSpace: .named("waveform")).onChanged { move($0.location.x) })
            .accessibilityLabel("Trim handle")
    }

    private func load() async {
        guard let audio = request.audio else { return }
        do {
            let duration = try await MediaAudio.duration(of: audio)
            span = span.lowerBound...max(span.lowerBound + 1, min(duration, span.upperBound))
            let samples = try await MediaAudio.samples(from: audio, start: span.lowerBound, end: span.upperBound)
            let bucket = max(1, samples.count / 1500)
            peaks = stride(from: 0, to: samples.count, by: bucket).map {
                MediaAudio.level(samples[$0..<min($0 + bucket, samples.count)])
            }
        } catch {
            message = error.localizedDescription
        }
    }

    private func preview() {
        guard let audio = request.audio else { return }
        stopPreview()
        let start = request.start, end = request.end
        previewTask = Task {
            do {
                let url = try await MediaAudio.export(from: audio, start: start, end: end)
                let sound = try AVAudioPlayer(contentsOf: url)
                player = sound
                sound.play()
            } catch {
                message = error.localizedDescription
            }
        }
    }

    private func stopPreview() {
        previewTask?.cancel()
        player?.stop()
    }

    private func extend(_ direction: Int) {
        let cues = immersion.cues
        if direction < 0, let previous = cues.last(where: { $0.end <= request.start + immersion.padding + 0.05 }) {
            request.start = max(0, previous.start - immersion.padding)
            request.sentence = previous.text + request.sentence
        } else if direction > 0, let next = cues.first(where: { $0.start >= request.end - immersion.padding - 0.05 }) {
            request.end = next.end + immersion.padding
            request.sentence += next.text
        }
        span = min(span.lowerBound, max(0, request.start - 4))...max(span.upperBound, request.end + 4)
        Task { await load() }
    }

    private func move(_ amount: Double) { request.frameTime = max(0, request.frameTime + amount) }

    private func finish(_ result: ReviewRequest?) {
        stopPreview()
        immersion.finishReview(result)
    }
}
