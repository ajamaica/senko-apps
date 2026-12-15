import SwiftUI

/// The timeline's clip content colours: the only colours the Videos editor adds to `SenkoColor`'s roles. Dark values
/// are the approved boards'; light values keep the clip-name chip (paper at 72 % over the fill, ink text) above 10:1 and
/// the waveform above 4.5:1 on the audio fill.
enum VideoClipColors {
    /// A video clip before its filmstrip arrives (and when its frames can't be read).
    static let video = SenkoColor.dynamic(0xB9CDD0, 0x3F5E63)
    /// Title and caption clips (graphic clips), plum.
    static let title = SenkoColor.dynamic(0xD9CCE2, 0x6B5876)
    /// Audio clips, olive.
    static let audio = SenkoColor.dynamic(0xCDD8B6, 0x4C5A3A)
    /// The waveform over an audio clip.
    static let waveform = SenkoColor.dynamic(0x4E5E36, 0xC9D6A8)
    /// The name chip's scrim: paper at 72 %.
    static let scrim = SenkoColor.paper.opacity(0.72)

    static func fill(_ content: VideoClipContent) -> Color {
        switch content {
        case .video: video
        case .title: title
        case .audio: audio
        }
    }
}

/// What a clip tile shows: a filmstrip (video, stills and mattes), a flat title fill, or a waveform.
enum VideoClipContent: Equatable {
    case video, title, audio

    /// `itemType` is the clip's project item type (`type` in the project's bins: "Movie", "Audio", "Graphic"…), nil
    /// when it isn't listed. A clip on an audio track, or of audio-only media, is audio; a graphic clip, or a clip with a
    /// text layer, is a title.
    static func of(_ clip: VideoJSON, audioTrack: Bool, itemType: String?) -> Self {
        if audioTrack || itemType == "Audio" { return .audio } // l10n-ok: an engine type
        if itemType == "Graphic" || hasTextLayer(clip) { return .title } // l10n-ok: an engine type
        return .video
    }
    static func hasTextLayer(_ clip: VideoJSON) -> Bool {
        // VideosModel.textLayerEffect, which is main-actor isolated.
        clip["effects"].array.contains { $0["effect"].text == "graphic_text" } // l10n-ok: an engine effect id
    }
    /// The track header's glyph.
    var symbol: String {
        switch self {
        case .video: "film"
        case .title: "textformat"
        case .audio: "waveform"
        }
    }
}
