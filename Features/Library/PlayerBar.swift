import MeariKit
import Observation
import SwiftUI

/// 재생 상태. 오디오 파일이 생기면 AVAudioPlayer를 붙인다. 지금은 위치만 다룬다.
@Observable
final class PlayerModel {
    private(set) var duration: TimeInterval = 0
    private(set) var currentTime: TimeInterval = 0
    private(set) var isPlaying = false
    private(set) var hasAudio = false
    var rate: Double = 1.0

    func load(_ lecture: Lecture?) {
        duration = lecture?.duration ?? 0
        currentTime = 0
        isPlaying = false
        hasAudio = false
    }

    func seek(to time: TimeInterval, play: Bool = false) {
        currentTime = min(max(0, time), duration)
        if play, hasAudio { isPlaying = true }
    }

    func togglePlay() {
        guard hasAudio else { return }
        isPlaying.toggle()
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
            ) { player.seek(to: $0) }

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
