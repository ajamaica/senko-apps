import SwiftUI

struct AudioWaveformView: View {
    let levels: [Float]

    var body: some View {
        GeometryReader { geometry in
            let count = WaveformSamples.barCount(width: geometry.size.width)
            HStack(spacing: 3) {
                ForEach(0..<count, id: \.self) { index in
                    let height = WaveformSamples.height(at: index, count: count, levels: levels)
                    // style: exception (Camera and media overlays: the waveform drawn from the live input level, its bars as before)
                    RoundedRectangle(cornerRadius: 2).fill(SenkoColor.ember)
                        .frame(width: 3, height: height)
                        .senkoAnimation(.quick, value: height)
                }
            }.frame(width: geometry.size.width, height: 32, alignment: .center)
        }.frame(height: 32)
    }
}
