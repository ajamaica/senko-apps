import Foundation

/// Every native tool the app offers the guest, registered with the Rust
/// runtime on first use of a sandbox.
enum NativeToolCatalog {
    /// The tools registered with the runtime: today's, plus `senko-code` and `senko-machines` while `CodeFeature` is on.
    private static let tools = entries(code: CodeFeature.isEnabled)

    /// The registered names, in order.
    static var names: [String] { tools.map(\.name) }

    /// The names with Code's tools (`code`) or without it, exactly today's list (pure, for tests).
    static func names(code: Bool) -> [String] { entries(code: code).map(\.name) }

    private static func entries(code: Bool) -> [(name: String, run: NativeTool.Handler)] {
        var all = today
        if code, let images = all.firstIndex(where: { $0.name == ImagesAgentTool.name }) {
            all.insert((CodeAgentTool.name, CodeAgentTool.run), at: images + 1)
            all.insert((MachinesAgentTool.name, MachinesAgentTool.run), at: images + 2)
        }
        return all
    }

    private static let today: [(name: String, run: NativeTool.Handler)] = [
        (ClipboardTool.name, ClipboardTool.run),
        (HealthTool.name, HealthTool.run),
        (PhotosTool.name, PhotosTool.run),
        (BluetoothTool.name, BluetoothTool.run),
        (HomeKitTool.name, HomeKitTool.run),
        (VisionTool.name, VisionTool.run),
        (OpenTool.name, OpenTool.run),
        (AlarmTool.name, AlarmTool.run),
        (MapsTool.name, MapsTool.run),
        (MediaTool.name, MediaTool.run),
        (NLPTool.name, NLPTool.run),
        (NotificationTool.name, NotificationTool.run),
        (SpeechTool.name, SpeechTool.run),
        (ModelUseTool.name, ModelUseTool.run),
        (DebugTool.name, DebugTool.run),
        (ConfigTool.name, ConfigTool.run),
        (SessionsTool.name, SessionsTool.run),
        (SpeakTool.name, SpeakTool.run),
        (FFmpegTool.name, FFmpegTool.run),
        (BrowserUseTool.name, BrowserUseTool.run),
        (PlayerTool.name, PlayerTool.run),
        (LocationTool.name, LocationTool.run),
        (WeatherTool.name, WeatherTool.run),
        (DeviceTool.name, DeviceTool.run),
        (DocsTool.name, DocsTool.run),
        (ImagesAgentTool.name, ImagesAgentTool.run),
        (SheetsTool.name, SheetsTool.run),
        (WaitTool.name, WaitTool.run),
        (VideosTool.name, VideosTool.run),
        (DecksTool.name, DecksTool.run),
        (CalendarTool.name, CalendarTool.run),
        (RemindersTool.name, RemindersTool.run),
        (ContactsTool.name, ContactsTool.run),
        (NFCTool.name, NFCTool.run),
        (SensorsTool.name, SensorsTool.run),
        (PublishTool.name, PublishTool.run),
        (CardsTool.name, CardsTool.run),
    ]

    /// Cancel hooks for tools in `tools`: the guest's `kill` reaches them instead of
    /// queuing for a thread that may never look at it.
    private static let aborts: [(name: String, abort: (Int32) -> Bool)] = [
        (FFmpegTool.name, FFmpegTool.abort),
    ]

    #if DEBUG
    /// Debug-build-only tools, each with an optional cancel hook.
    private static let debugTools: [(name: String, run: NativeTool.Handler, abort: ((Int32) -> Bool)?)] = [
        (HangTestTool.name, HangTestTool.run, HangTestTool.abort),
    ]
    #endif

    /// Idempotent: the first call registers, later calls do nothing.
    static func registerAll() { _ = registered }

    private static let registered: Void = {
        for tool in tools where !NativeTool.register(tool.name, handler: tool.run) {
            logger.error("[NativeTools] failed to register \(tool.name)")
        }
        for hook in aborts where !NativeTool.setAbort(hook.name, hook.abort) {
            logger.error("[NativeTools] failed to register the \(hook.name) abort handler")
        }
        #if DEBUG
        for tool in debugTools {
            guard NativeTool.register(tool.name, handler: tool.run) else {
                logger.error("[NativeTools] failed to register \(tool.name)")
                continue
            }
            if let abort = tool.abort { NativeTool.setAbort(tool.name, abort) }
        }
        #endif
    }()

    private static let logger = AppLogger(category: "NativeTools")
}
