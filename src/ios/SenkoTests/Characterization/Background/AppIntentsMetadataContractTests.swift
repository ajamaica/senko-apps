import Foundation
import XCTest
@testable import Senko

/// Snapshot of the App Intents contract as the system sees it: the metadata
/// Xcode extracts into `Senko.app/Metadata.appintents` (BI spec §5). Intent
/// type names, parameter property names, titles, defaults, summaries, entity
/// properties, Quick Task cases and Siri phrases are persisted in users'
/// shortcuts or trained by users, so any change here must be deliberate.
/// Plus the AppShortcuts.strings tables that translate the phrases.
final class AppIntentsMetadataContractTests: XCTestCase {
    private static let intents = ["AskSenkoIntent", "QuickTaskIntent", "SendPromptIntent", "FollowUpSessionIntent",
                                  "RetryRunIntent", "ListSessionsIntent", "OpenSessionIntent", "GetSessionStatusIntent"]
    private static let entities = ["SendPromptResult", "SessionEntity", "SessionStatus", "ModelSelectionEntity",
                                   "UserMessageEntity"]

    private func metadata() throws -> [String: Any] {
        let url = try XCTUnwrap(Bundle.main.url(forResource: "extract", withExtension: "actionsdata",
                                                subdirectory: "Metadata.appintents"))
        return try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
    }

    private func key(_ any: Any?) -> String { (any as? [String: Any])?["key"] as? String ?? "" }
    private func flag(_ any: Any?) -> String { (any as? Bool) == true ? "true" : "false" }

    private func type(_ any: Any?) -> String {
        guard let dict = any as? [String: Any], let (kind, innerAny) = dict.first else { return "?" }
        let inner = innerAny as? [String: Any] ?? [:]
        let w = inner["wrapper"] as? [String: Any] ?? inner
        switch kind {
        case "primitive": return "prim:\(w["typeIdentifier"] ?? "")"
        case "intents": return "intents:\(w["typeIdentifier"] ?? "")"
        case "entity": return "entity:\(w["typeName"] ?? "")"
        case "linkEnumeration": return "enum:\(w["identifier"] ?? "")"
        case "array": return "[\(type(w["memberValueType"]))]"
        default: return kind
        }
    }

    private func digest(_ d: [String: Any]) -> String {
        var out: [String] = []
        let actions = d["actions"] as? [String: [String: Any]] ?? [:]
        for id in Self.intents {
            let a = actions[id] ?? [:]
            out.append("intent \(id) title=\"\(key(a["title"]))\" openApp=\(flag(a["openAppWhenRun"])) discoverable=\(flag(a["isDiscoverable"]))")
            let summary = ((a["actionConfiguration"] as? [String: Any])?["actionSummary"] as? [String: Any])?["wrapper"] as? [String: Any]
            if let summary {
                let format = (summary["summaryString"] as? [String: Any])?["formatString"] as? String ?? ""
                let more = (summary["otherParameterIdentifiers"] as? [String] ?? []).joined(separator: ",")
                out.append("  summary \"\(format)\" more=\(more)")
            } else {
                out.append("  summary none")
            }
            for p in a["parameters"] as? [[String: Any]] ?? [] {
                var line = "  param \(p["name"] as? String ?? "") \"\(key(p["title"]))\" optional=\(flag(p["isOptional"])) type=\(type(p["valueType"]))"
                let meta = p["typeSpecificMetadata"] as? [Any] ?? []
                var i = 0
                while i + 1 < meta.count {
                    if meta[i] as? String == "LNValueTypeSpecificMetadataKeyDefaultValue",
                       let (t, v) = (meta[i + 1] as? [String: Any])?.first {
                        let value = (v as? [String: Any])?["wrapper"] ?? v
                        line += " default=\(t):\(value)"
                    }
                    i += 2
                }
                out.append(line)
            }
        }
        let entities = d["entities"] as? [String: [String: Any]] ?? [:]
        for id in Self.entities {
            let e = entities[id] ?? [:]
            out.append("entity \(id) \"\(key(e["displayTypeName"]))\"")
            for p in e["properties"] as? [[String: Any]] ?? [] {
                out.append("  prop \(p["identifier"] as? String ?? "") \"\(key(p["title"]))\"")
            }
        }
        for e in d["enums"] as? [[String: Any]] ?? [] {
            out.append("enum \(e["identifier"] as? String ?? "") \"\(key(e["displayTypeName"]))\"")
            for c in e["cases"] as? [[String: Any]] ?? [] {
                let title = (c["displayRepresentation"] as? [String: Any])?["title"]
                out.append("  case \(c["identifier"] as? String ?? "") \"\(key(title))\"")
            }
        }
        for s in d["autoShortcuts"] as? [[String: Any]] ?? [] {
            out.append("shortcut \(s["actionIdentifier"] as? String ?? "") \"\(key(s["shortTitle"]))\" \(s["systemImageName"] as? String ?? "")")
            for p in s["phraseTemplates"] as? [[String: Any]] ?? [] {
                out.append("  phrase \"\(p["key"] as? String ?? "")\"")
            }
        }
        return out.joined(separator: "\n")
    }

    func testIntentsEntitiesAndShortcutsSnapshot() throws {
        let actual = digest(try metadata())
        XCTAssertEqual(actual, Self.golden)
        if actual != Self.golden { print("APPINTENTS-DIGEST-BEGIN\n\(actual)\nAPPINTENTS-DIGEST-END") }
    }

    func testRetryRunIsNotAnAppShortcutAndRemovedIntentsStayGone() throws {
        let d = try metadata()
        let shortcuts = (d["autoShortcuts"] as? [[String: Any]] ?? []).compactMap { $0["actionIdentifier"] as? String }
        XCTAssertFalse(shortcuts.contains("RetryRunIntent"), "iOS 16 launch crash (BI R10)")
        XCTAssertFalse(shortcuts.contains("GetSessionStatusIntent"))
        let actions = d["actions"] as? [String: Any] ?? [:]
        XCTAssertNil(actions["OpenWebAppIntent"])
    }

    /// Every shipped locale translates exactly the registered phrases (keys are the English phrases).
    func testAppShortcutsTablesCoverEveryPhraseInEveryLocale() throws {
        let d = try metadata()
        let phrases = Set((d["autoShortcuts"] as? [[String: Any]] ?? []).flatMap { s in
            (s["phraseTemplates"] as? [[String: Any]] ?? []).compactMap { $0["key"] as? String }
        })
        XCTAssertEqual(phrases.count, 23)
        let locales = Bundle.main.infoDictionary?["CFBundleLocalizations"] as? [String] ?? []
        XCTAssertEqual(locales.count, 23)
        for locale in locales {
            let path = try XCTUnwrap(Bundle.main.path(forResource: "AppShortcuts", ofType: "strings", inDirectory: nil,
                                                      forLocalization: locale), locale)
            let table = try XCTUnwrap(NSDictionary(contentsOfFile: path) as? [String: String], locale)
            XCTAssertEqual(Set(table.keys), phrases, locale)
            for (k, v) in table {
                XCTAssertTrue(v.contains("${applicationName}"), "\(locale): \(k) keeps the app-name placeholder")
            }
        }
    }

    /// The upstream-era translations users have trained Siri with.
    func testChinesePhraseTranslations() throws {
        for (locale, expected) in Self.chinese {
            let path = try XCTUnwrap(Bundle.main.path(forResource: "AppShortcuts", ofType: "strings", inDirectory: nil,
                                                      forLocalization: locale))
            let table = try XCTUnwrap(NSDictionary(contentsOfFile: path) as? [String: String])
            XCTAssertEqual(table, expected, locale)
        }
    }

    private static let golden = """
        intent AskSenkoIntent title="Ask Senko" openApp=true discoverable=true
          summary "Ask Senko ${prompt}" more=session
          param prompt "Prompt" optional=false type=prim:0
          param session "Session" optional=true type=entity:SessionEntity
        intent QuickTaskIntent title="Quick Task" openApp=false discoverable=true
          summary "Run ${task} in Senko" more=files,model,waitForResult,sendCompletionNotification
          param task "Task" optional=false type=enum:QuickTask
          param files "Attachments" optional=true type=[intents:12]
          param model "Model" optional=true type=entity:ModelSelectionEntity
          param waitForResult "Wait for Result" optional=false type=prim:1 default=int:0
          param sendCompletionNotification "Send Notifications" optional=false type=prim:1 default=int:1
        intent SendPromptIntent title="Send Prompt" openApp=false discoverable=true
          summary "Send ${prompt} to Senko" more=files,session,model,waitForResult,sendCompletionNotification
          param prompt "Prompt" optional=false type=prim:0
          param files "Attachments" optional=true type=[intents:12]
          param session "Session" optional=true type=entity:SessionEntity
          param model "Model" optional=true type=entity:ModelSelectionEntity
          param waitForResult "Wait for Result" optional=false type=prim:1 default=int:0
          param sendCompletionNotification "Send Notifications" optional=false type=prim:1 default=int:1
        intent FollowUpSessionIntent title="Follow Up Session" openApp=false discoverable=true
          summary "Send ${prompt} to ${session}" more=files,waitForResult,sendCompletionNotification
          param session "Session" optional=false type=entity:SessionEntity
          param prompt "Prompt" optional=false type=prim:0
          param files "Attachments" optional=true type=[intents:12]
          param waitForResult "Wait for Result" optional=false type=prim:1 default=int:0
          param sendCompletionNotification "Send Notifications" optional=false type=prim:1 default=int:1
        intent RetryRunIntent title="Retry Run" openApp=false discoverable=true
          summary "Retry ${session} from ${message}" more=files,waitForResult,sendCompletionNotification
          param session "Session" optional=false type=entity:SessionEntity
          param message "Message" optional=true type=entity:UserMessageEntity
          param files "Attachments" optional=true type=[intents:12]
          param waitForResult "Wait for Result" optional=false type=prim:1 default=int:0
          param sendCompletionNotification "Send Notifications" optional=false type=prim:1 default=int:1
        intent ListSessionsIntent title="List Sessions" openApp=false discoverable=true
          summary none
        intent OpenSessionIntent title="Open Session" openApp=true discoverable=true
          summary none
          param session "Session" optional=false type=entity:SessionEntity
        intent GetSessionStatusIntent title="Get Session Status" openApp=false discoverable=false
          summary none
          param sessionID "Session ID" optional=false type=prim:0
        entity SendPromptResult "Prompt Result"
          prop sessionId "Session ID"
          prop runId "Run ID"
          prop modelName "Model"
          prop status "Status"
          prop isNewSession "Is New Session"
          prop prompt "Prompt"
          prop responseText "Response"
        entity SessionEntity "Session"
        entity SessionStatus "Session Status"
          prop sessionId "Session ID"
          prop title "Title"
          prop modelName "Model"
          prop isRunning "Is Running"
          prop lastMessage "Last Message"
          prop lastTool "Last Tool"
          prop updatedAt "Updated At"
        entity ModelSelectionEntity "Default Model"
        entity UserMessageEntity "User Message"
        enum QuickTask "Quick Task"
          case analyzeSleep "Analyze Sleep"
          case healthReport "Health Report"
          case checkWeather "Check Weather"
          case morningBriefing "Morning Briefing"
          case checkCalendar "Check Calendar"
          case takePhoto "Take Photo"
          case setAlarm "Set Alarm"
          case controlHome "Control Home"
        enum SenkoConversationAttribute ""
          case pinned "Pinned"
          case running "Working"
        enum SenkoMessageAttribute ""
          case failed "Failed"
        enum SenkoMessageDestinationCases "SenkoMessageDestinationCases"
          case people "People"
          case messagePerson "Message Person"
          case messagePeople "Message People"
        enum SenkoMessageEffect ""
          case none "None"
        enum SenkoMessageType ""
          case unspecified "Unspecified"
        enum SenkoPhotoAssetType ""
          case image "Image"
        enum SenkoPhotoFilterType ""
          case mono "Desaturate"
          case invert "Invert"
          case blur "Blur"
          case sharpen "Sharpen"
          case solarize "Solarize"
          case findEdges "Find edges"
        enum SenkoPhotoRotationDirection ""
          case clockwise "Clockwise"
          case counterclockwise "Counterclockwise"
        enum SenkoReadReactionCases "SenkoReadReactionCases"
          case customReaction "Custom Reaction"
          case attributedString "Attributed String"
        enum SenkoTapback ""
          case none "None"
        shortcut AskSenkoIntent "Ask Senko" text.bubble
          phrase "Ask ${applicationName}"
          phrase "Ask ${applicationName} a question"
          phrase "Talk to ${applicationName}"
          phrase "New ${applicationName} chat"
        shortcut QuickTaskIntent "Quick Task" bolt.fill
          phrase "Run a ${applicationName} quick task"
          phrase "Use ${applicationName} quick task"
          phrase "Run ${task} in ${applicationName}"
        shortcut SendPromptIntent "Send Prompt" message.fill
          phrase "Send a prompt to ${applicationName}"
          phrase "Ask ${applicationName} something"
          phrase "Start a ${applicationName} task"
        shortcut ListSessionsIntent "List Sessions" list.bullet
          phrase "List ${applicationName} sessions"
          phrase "Show ${applicationName} chats"
        shortcut FollowUpSessionIntent "Follow Up" arrowshape.turn.up.backward.fill
          phrase "Follow up a ${applicationName} session"
          phrase "Continue a ${applicationName} session"
        shortcut OpenSessionIntent "Open Session" arrow.up.forward.square
          phrase "Open a ${applicationName} session"
          phrase "Open ${session} in ${applicationName}"
          phrase "Continue ${session} in ${applicationName}"
        shortcut OpenArtifactIntent "Open Artifact" square.grid.2x2
          phrase "Open an artifact in ${applicationName}"
          phrase "Open ${artifact} in ${applicationName}"
        shortcut StartVoiceConversationIntent "Voice Conversation" mic
          phrase "Start a voice conversation with ${applicationName}"
          phrase "Speak to ${applicationName}"
        shortcut StopTaskIntent "Stop Task" stop.circle
          phrase "Stop the current ${applicationName} task"
          phrase "Stop a task in ${applicationName}"
        """

    private static let chinese: [String: [String: String]] = [
        "zh-Hans": [
            "Ask ${applicationName}": "问问${applicationName}",
            "Ask ${applicationName} a question": "问${applicationName}一个问题",
            "Ask ${applicationName} something": "问${applicationName}点事",
            "Continue ${session} in ${applicationName}": "在 ${applicationName} 中继续 ${session}",
            "Continue a ${applicationName} session": "继续${applicationName}会话",
            "Follow up a ${applicationName} session": "跟进${applicationName}会话",
            "List ${applicationName} sessions": "列出${applicationName}会话",
            "New ${applicationName} chat": "新建${applicationName}对话",
            "Open ${artifact} in ${applicationName}": "在 ${applicationName} 中打开 ${artifact}",
            "Open ${session} in ${applicationName}": "在 ${applicationName} 中打开 ${session}",
            "Open a ${applicationName} session": "打开${applicationName}会话",
            "Open an artifact in ${applicationName}": "在 ${applicationName} 中打开作品",
            "Run ${task} in ${applicationName}": "在 ${applicationName} 中运行 ${task}",
            "Run a ${applicationName} quick task": "运行${applicationName}快捷任务",
            "Send a prompt to ${applicationName}": "给${applicationName}发送提示",
            "Show ${applicationName} chats": "显示${applicationName}聊天",
            "Speak to ${applicationName}": "与 ${applicationName} 语音交流",
            "Start a ${applicationName} task": "开始一个${applicationName}任务",
            "Start a voice conversation with ${applicationName}": "与 ${applicationName} 开始语音对话",
            "Stop a task in ${applicationName}": "停止 ${applicationName} 中的任务",
            "Stop the current ${applicationName} task": "停止当前的 ${applicationName} 任务",
            "Talk to ${applicationName}": "跟${applicationName}聊聊",
            "Use ${applicationName} quick task": "使用${applicationName}快捷任务",
        ],
        "zh-Hant": [
            "Ask ${applicationName}": "問問${applicationName}",
            "Ask ${applicationName} a question": "問${applicationName}一個問題",
            "Ask ${applicationName} something": "問${applicationName}一些事",
            "Continue ${session} in ${applicationName}": "在 ${applicationName} 中繼續 ${session}",
            "Continue a ${applicationName} session": "繼續${applicationName}會話",
            "Follow up a ${applicationName} session": "跟進${applicationName}會話",
            "List ${applicationName} sessions": "列出${applicationName}會話",
            "New ${applicationName} chat": "新增${applicationName}對話",
            "Open ${artifact} in ${applicationName}": "在 ${applicationName} 中開啟 ${artifact}",
            "Open ${session} in ${applicationName}": "在 ${applicationName} 中開啟 ${session}",
            "Open a ${applicationName} session": "開啟${applicationName}會話",
            "Open an artifact in ${applicationName}": "在 ${applicationName} 中開啟作品",
            "Run ${task} in ${applicationName}": "在 ${applicationName} 中執行 ${task}",
            "Run a ${applicationName} quick task": "執行${applicationName}快捷任務",
            "Send a prompt to ${applicationName}": "傳送提示給${applicationName}",
            "Show ${applicationName} chats": "顯示${applicationName}聊天",
            "Speak to ${applicationName}": "與 ${applicationName} 語音交流",
            "Start a ${applicationName} task": "開始一個${applicationName}任務",
            "Start a voice conversation with ${applicationName}": "與 ${applicationName} 開始語音對話",
            "Stop a task in ${applicationName}": "停止 ${applicationName} 中的任務",
            "Stop the current ${applicationName} task": "停止目前的 ${applicationName} 任務",
            "Talk to ${applicationName}": "跟${applicationName}聊聊",
            "Use ${applicationName} quick task": "使用${applicationName}快捷任務",
        ],
    ]
}
