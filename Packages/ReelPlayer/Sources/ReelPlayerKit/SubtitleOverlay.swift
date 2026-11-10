import SwiftUI

/// One subtitle cue for engines that hand cues to the host.
/// Bitmap cues carry their width as a share of the subtitle canvas (0…1), so they scale to the screen whatever the video size.
public enum OverlayCue: Identifiable, Sendable {
    case text(id: Int, String)
    case image(id: Int, CGImage, widthFraction: CGFloat)
    public var id: Int { switch self { case let .text(id, _), let .image(id, _, _): id } }
}

/// Subtitles live in a band at the bottom of the screen, never over the whole picture:
/// white text with a black outline, 46 pt, at most 3 lines; bitmap cues at their authored size, capped to that band.
public struct SubtitleOverlay: View {
    let cues: [OverlayCue]
    public init(cues: [OverlayCue]) { self.cues = cues }

    public var body: some View {
        GeometryReader { geo in
            let band = CGSize(width: geo.size.width - 240, height: geo.size.height * Self.maxBandShare)
            VStack(spacing: 6) {
                ForEach(cues) { cue in
                    switch cue {
                    case let .text(_, text):
                        OutlinedText(text: text)
                    case let .image(_, image, widthFraction):
                        let size = Self.imageSize(pixels: CGSize(width: image.width, height: image.height),
                                                  widthFraction: widthFraction, screenWidth: geo.size.width, band: band)
                        Image(decorative: image, scale: 1).resizable().frame(width: size.width, height: size.height)
                    }
                }
            }
            .frame(maxWidth: band.width, maxHeight: band.height, alignment: .bottom)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
            .padding(.bottom, 70)
        }
        .allowsHitTesting(false)
    }

    /// The most of the screen's height subtitles may cover.
    static let maxBandShare: CGFloat = 0.3

    /// A bitmap cue's size on screen: its share of the canvas width times the screen width (aspect kept),
    /// shrunk to fit the bottom band. With no usable share, the pixels are drawn 1:1 and shrunk the same way.
    static func imageSize(pixels: CGSize, widthFraction: CGFloat, screenWidth: CGFloat, band: CGSize) -> CGSize {
        guard pixels.width > 0, pixels.height > 0 else { return .zero }
        let width = widthFraction > 0 && widthFraction <= 1 ? screenWidth * widthFraction : pixels.width
        let fit = min(1, band.width / width, band.height / (width * pixels.height / pixels.width))
        return CGSize(width: width * fit, height: width * pixels.height / pixels.width * fit)
    }
}

struct OutlinedText: View {
    let text: String
    var body: some View {
        let label = Text(text).font(.system(size: 46, weight: .semibold)).multilineTextAlignment(.center).lineLimit(3)
        ZStack {
            ForEach(0..<8, id: \.self) { i in
                let angle = Double(i) * .pi / 4
                label.foregroundStyle(.black).offset(x: cos(angle) * 2.5, y: sin(angle) * 2.5)
            }
            label.foregroundStyle(.white)
        }
    }
}
