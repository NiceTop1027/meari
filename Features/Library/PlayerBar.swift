import AVFoundation
import MeariKit
import Observation
import SwiftUI

/// 재생 상태 (A-05 플레이어). 채널별 m4a를 같은 시각에 맞춰 함께 튼다.
@Observable
final class PlayerModel {
    private(set) var duration: TimeInterval = 0
    private(set) var currentTime: TimeInterval = 0
    private(set) var isPlaying = false
    var hasAudio: Bool { !players.isEmpty }
    var rate: Double = 1.0 {
        didSet { players.forEach { $0.player.rate = Float(rate) } }
    }

    @ObservationIgnored private var players: [(player: AVAudioPlayer, offset: TimeInterval)] = []
    @ObservationIgnored private var ticker: Timer?

    func load(_ lecture: Lecture?) {
        stop()
        players = (lecture?.audio ?? []).compactMap { audio in
            guard let player = try? AVAudioPlayer(contentsOf: audio.url) else { return nil }
            player.enableRate = true
            player.rate = Float(rate)
            player.prepareToPlay()
            return (player, audio.startOffset)
        }
        let audioEnd = players.map { $0.offset + $0.player.duration }.max() ?? 0
        duration = max(lecture?.duration ?? 0, audioEnd)
        currentTime = 0
    }

    func seek(to time: TimeInterval, play: Bool = false) {
        currentTime = min(max(0, time), duration)
        for (player, offset) in players {
            player.currentTime = max(0, currentTime - offset)
        }
        if play { start() }
    }

    func togglePlay() {
        isPlaying ? pause() : start()
    }

    private func start() {
        guard let first = players.first?.player else { return }
        if currentTime >= duration - 0.05 { seek(to: 0) }
        let at = first.deviceCurrentTime + 0.05
        for (player, _) in players {
            player.rate = Float(rate)
            player.play(atTime: at)
        }
        isPlaying = true
        startTicker()
    }

    private func pause() {
        players.forEach { $0.player.pause() }
        isPlaying = false
        ticker?.invalidate()
        ticker = nil
    }

    func stop() {
        pause()
        players.forEach { $0.player.stop() }
    }

    private func startTicker() {
        ticker?.invalidate()
        let timer = Timer(timeInterval: 0.1, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.tick() }
        }
        RunLoop.main.add(timer, forMode: .common)
        ticker = timer
    }

    private func tick() {
        guard let (player, offset) = players.first else { return }
        if player.isPlaying {
            currentTime = min(duration, offset + player.currentTime)
        } else if isPlaying {
            // 끝까지 재생됨
            isPlaying = false
            currentTime = duration
            ticker?.invalidate()
            ticker = nil
        }
    }

    static let rates: [Double] = [0.75, 1.0, 1.25, 1.5, 1.75, 2.0]

    static func label(for rate: Double) -> String {
        rate == rate.rounded() ? String(format: "%.1f×", rate) : String(format: "%.2g×", rate)
    }
}

/// 하단 플레이어 바: 재생, 현재 시각, 마커 점이 있는 위치 막대, 배속.
struct PlayerBar: View {
    let player: PlayerModel
    let lecture: Lecture

    var body: some View {
        HStack(spacing: 12) {
            Button {
                player.togglePlay()
            } label: {
                Image(systemName: player.isPlaying ? "pause.fill" : "play.fill")
                    .frame(width: 16)
            }
            .buttonStyle(.borderless)
            .keyboardShortcut(.space, modifiers: [])
            .disabled(!player.hasAudio)
            .help(player.hasAudio ? "재생/정지 (Space)" : "이 강의는 오디오가 없어요")
            .accessibilityLabel(player.isPlaying ? "정지" : "재생")

            Text(MeariFormat.timeOfDay(lecture.startedAt.addingTimeInterval(player.currentTime)))
                .font(.callout)
                .monospacedDigit()
                .help("녹음 시작부터 \(MeariFormat.clock(player.currentTime))")

            Scrubber(
                value: player.currentTime,
                duration: player.duration,
                markers: lecture.markers
            ) { player.seek(to: $0, play: player.isPlaying) }

            Text(MeariFormat.clock(player.currentTime))
                .font(.callout)
                .foregroundStyle(.secondary)
                .monospacedDigit()

            Menu {
                ForEach(PlayerModel.rates, id: \.self) { rate in
                    Button(PlayerModel.label(for: rate)) { player.rate = rate }
                }
            } label: {
                Text(PlayerModel.label(for: player.rate))
                    .monospacedDigit()
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
            .help("재생 속도")
        }
        .padding(.horizontal, 18)
        .frame(height: 44)
        .background(.bar)
        .onDisappear { player.stop() }
    }
}

private struct Scrubber: View {
    let value: TimeInterval
    let duration: TimeInterval
    let markers: [TimeInterval]
    let onSeek: (TimeInterval) -> Void

    var body: some View {
        GeometryReader { geometry in
            let width = geometry.size.width
            let fraction = duration > 0 ? min(1, value / duration) : 0
            ZStack(alignment: .leading) {
                Capsule()
                    .fill(.quaternary)
                    .frame(height: 4)
                Capsule()
                    .fill(Color.accentColor)
                    .frame(width: width * fraction, height: 4)
                ForEach(markers, id: \.self) { marker in
                    Circle()
                        .fill(Color(nsColor: .systemOrange))
                        .frame(width: 7, height: 7)
                        .offset(x: duration > 0 ? width * min(1, marker / duration) - 3.5 : 0)
                }
            }
            .frame(maxHeight: .infinity)
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { drag in
                        guard width > 0 else { return }
                        onSeek(min(max(0, drag.location.x / width), 1) * duration)
                    }
            )
        }
        .frame(height: 18)
        .accessibilityElement()
        .accessibilityLabel("재생 위치")
        .accessibilityValue(MeariFormat.clock(value))
        .accessibilityAdjustableAction { direction in
            switch direction {
            case .increment: onSeek(value + 5)
            case .decrement: onSeek(value - 5)
            @unknown default: break
            }
        }
    }
}
