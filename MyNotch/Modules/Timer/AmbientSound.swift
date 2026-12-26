import Foundation

nonisolated enum AmbientSound: String, Codable, CaseIterable, Sendable {
    case white, pink, brown, rain, file

    static let generated: [AmbientSound] = [.white, .pink, .brown, .rain]

    var title: String {
        switch self {
        case .white: L10n.tr("백색 소음", en: "White noise")
        case .pink: L10n.tr("분홍 소음", en: "Pink noise")
        case .brown: L10n.tr("갈색 소음", en: "Brown noise")
        case .rain: L10n.tr("빗소리", en: "Rain")
        case .file: L10n.tr("내 파일", en: "My file")
        }
    }
}

/// 사용자가 고른 오디오 파일. 복사하지 않고 원본을 가리키는 북마크만 갖는다.
nonisolated struct AmbientFile: Codable, Equatable, Sendable {
    var bookmark: Data
    var name: String
}

nonisolated struct AmbientSettings: Codable, Equatable, Sendable {
    var isOn = false
    var sound = AmbientSound.rain
    /// 화면에 보이는 0에서 1 사이의 양.
    var volume = 0.5
    var file: AmbientFile?

    /// 귀는 소리 크기를 로그에 가깝게 느끼므로 제곱해서 낮은 쪽을 고르게 편다.
    var gain: Float { Float(min(max(volume, 0), 1) * min(max(volume, 0), 1)) }
}

/// 소리 한 채널을 만드는 순수한 계산. 값은 늘 -1에서 1 사이다.
///
/// 실시간 스레드에서 돌기 때문에 배열이나 클래스를 쓰지 않아 메모리를 잡지 않는다.
nonisolated struct NoiseGenerator {
    /// 필터 계수를 이 속도에 맞췄다. 장치의 속도가 다르면 엔진이 변환한다.
    static let sampleRate = 48_000.0

    /// 감쇠하며 도는 벡터 하나가 물방울 하나다. 표본마다 곱셈만 하고 `sin`은 떨어질 때만 부른다.
    private struct Drop {
        var x: Float = 0, y: Float = 0
        var cosine: Float = 0, sine: Float = 0
    }

    private let sound: AmbientSound
    private var random: UInt32
    private var pink: (Float, Float, Float, Float, Float, Float, Float) = (0, 0, 0, 0, 0, 0, 0)
    private var brown: Float = 0
    private var low: Float = 0
    private var gust: Float = 1, gustTarget: Float = 1
    private var drops = InlineArray<6, Drop>(repeating: Drop())
    private var nextDrop = 0

    init(_ sound: AmbientSound, seed: UInt32) {
        self.sound = sound
        // xorshift는 0에서 벗어나지 못한다.
        random = seed == 0 ? 1 : seed
    }

    mutating func next() -> Float {
        let value: Float = switch sound {
        case .white: white() * 0.25
        case .pink: pinkNoise() * 0.09
        case .brown: brownNoise() * 3.5
        case .rain: rain()
        case .file: 0
        }
        return min(max(value, -1), 1)
    }

    private mutating func white() -> Float {
        random ^= random << 13
        random ^= random >> 17
        random ^= random << 5
        return Float(Int32(bitPattern: random)) / 2_147_483_648
    }

    /// 0에서 1 사이의 고른 난수.
    private mutating func uniform() -> Float { (white() + 1) / 2 }

    /// Paul Kellet의 근사 필터. 옥타브마다 3dB씩 줄어든다.
    private mutating func pinkNoise() -> Float {
        let input = white()
        pink.0 = 0.99886 * pink.0 + input * 0.0555179
        pink.1 = 0.99332 * pink.1 + input * 0.0750759
        pink.2 = 0.96900 * pink.2 + input * 0.1538520
        pink.3 = 0.86650 * pink.3 + input * 0.3104856
        pink.4 = 0.55000 * pink.4 + input * 0.5329522
        pink.5 = -0.7616 * pink.5 - input * 0.0168980
        let sum = pink.0 + pink.1 + pink.2 + pink.3 + pink.4 + pink.5 + pink.6 + input * 0.5362
        pink.6 = input * 0.115926
        return sum
    }

    /// 백색 소음을 조금씩 새게 적분한다. 새지 않으면 값이 한쪽으로 흘러간다.
    private mutating func brownNoise() -> Float {
        brown = (brown + 0.02 * white()) / 1.02
        return brown
    }

    /// 낮은 소리를 걷어낸 소음이 멀리서 내리는 비, 짧게 울리는 높은 소리가 가까이 떨어지는 방울이다.
    private mutating func rain() -> Float {
        let noise = pinkNoise()
        low += (noise - low) * 0.045
        // 몇 초마다 빗줄기가 조금씩 세지고 약해진다.
        if uniform() < 1 / 120_000 { gustTarget = 0.75 + uniform() * 0.5 }
        gust += (gustTarget - gust) * 0.00002
        var output = (noise - low) * 0.075 * gust

        // 1초에 평균 28방울. 대부분 작고 드물게 크다.
        if uniform() < 28 / 48_000 {
            let frequency = 900 + 4200 * uniform(), size = uniform()
            let angle = 2 * Float.pi * frequency / Float(Self.sampleRate)
            let decay = exp(-1 / (Float(Self.sampleRate) * (0.002 + 0.006 * uniform())))
            // 0에서 시작하는 사인이라 떨어지는 순간에도 딱 소리가 나지 않는다.
            drops[nextDrop] = Drop(x: 0, y: 0.03 + 0.2 * size * size * size, cosine: decay * cos(angle), sine: decay * sin(angle))
            nextDrop = (nextDrop + 1) % 6
        }
        for index in 0..<6 {
            let drop = drops[index]
            drops[index].x = drop.x * drop.cosine + drop.y * drop.sine
            drops[index].y = drop.y * drop.cosine - drop.x * drop.sine
            output += drops[index].x
        }
        return output
    }
}
