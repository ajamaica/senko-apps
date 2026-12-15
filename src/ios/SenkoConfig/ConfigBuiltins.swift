import Foundation

/// The built-in `senko-config` fields. Each UserDefaults key and type here is
/// owned by the feature that uses it; the config layer reads and writes it with
/// the same type, or goes through the owner's API when the write has side
/// effects.
@MainActor
enum ConfigBuiltins {

    static func registerAll(in registry: ConfigRegistry) {
        let groups: [[ConfigField]] = [
            memory, soul, session, aggregates, providerAdjacent, defaults, sync, rootfsMirror,
            system, appearance, chat, files, browser, speech, background, logs, permissions,
        ]
        for field in groups.joined() { registry.register(field) }
        for collection in ConfigCollections.all { registry.register(collection) }
    }

    private static var store: ProviderConfigStore { .shared }

    // MARK: - memory

    private static var memory: [ConfigField] {
        [.bool("memory.enabled", "Memory", "Default memory toggle for NEW chat sessions. Sessions already open keep their own toggle.",
               key: "memory.global.enabled", default: true)]
    }

    // MARK: - soul

    static let soulIconHelp = """
        The assistant's identity icon (SOUL.md frontmatter). Either ONE emoji \
        (a single grapheme: flags, ZWJ sequences and skin tones count as one), or an image.
        IMAGE SOURCES accepted: a data URI (data:image/png;base64,…, also image/jpeg, \
        image/webp, image/gif, image/heic, image/tiff), bare base64, a senko:// resource, \
        a file path inside the Senko folders (e.g. /root/icon.png), or an https:// (or http://) URL \
        (private, loopback and link-local hosts are refused).
        Images are processed like the Settings picker: centre-cropped to a square, at most \
        96x96, re-encoded as PNG. The app draws rounded corners itself.
        TRANSPARENCY — not required: opaque images are fine.
        An empty string clears the icon back to the default.
        `get soul.icon` reads the JSON VALUE: the emoji, or the literal "<image>" for an \
        image (the bytes are never returned). The sheet shows <image>; the audit log and response show "<image>".
        Large values: write the quoted data URI to a file, then \
        `senko-config set soul.icon --file /tmp/icon.json` where /tmp/icon.json holds "data:image/png;base64,…".
        Not revertable from the audit log.
        """

    private static func loadSoul() -> SoulFile {
        SoulStore.load() ?? SoulFile(metadata: .default, body: "")
    }

    private static func editSoul(_ edit: (inout SoulFile) throws -> Void) throws {
        var file = loadSoul()
        try edit(&file)
        do { try SoulStore.save(file) } catch { throw ConfigError.ioError(error.localizedDescription) }
    }

    private static var soul: [ConfigField] {
        [
            ConfigField(path: "soul.name", name: "Assistant name", description: "Name the assistant uses for itself (SOUL.md).",
                        schema: .string(max: 64),
                        read: { .string(loadSoul().metadata.name) },
                        write: { value in
                            let name = (value.stringValue ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                            guard !name.isEmpty else { throw ConfigError.invalidValue("soul.name cannot be empty") }
                            try editSoul { $0.metadata.name = name }
                        }),
            ConfigField(path: "soul.style", name: "Style", description: "Short tone/style line for the assistant (SOUL.md).",
                        schema: .string(max: 200),
                        read: { .string(loadSoul().metadata.style) },
                        write: { value in try editSoul { $0.metadata.style = value.stringValue ?? "" } }),
            ConfigField(path: "soul.icon", name: "Identity icon", description: soulIconHelp,
                        schema: .string(max: SoulIconSource.maxInlineBase64Chars), risk: .sensitive, revertable: false,
                        read: {
                            let icon = loadSoul().metadata.icon
                            return .string(SoulIconImage.isDataURI(icon) ? ConfigRedaction.imagePlaceholder : icon)
                        },
                        write: { value in try writeSoulIcon(value.stringValue ?? "") }),
            ConfigField(path: "soul.lang", name: "Language", description: "Language the assistant answers in: auto, zh or en.",
                        schema: .oneOf(["auto", "zh", "en"]),
                        read: {
                            let lang = loadSoul().metadata.lang
                            return .string(["auto", "zh", "en"].contains(lang) ? lang : "auto")
                        },
                        write: { value in try editSoul { $0.metadata.lang = value.stringValue ?? "auto" } }),
            ConfigField(path: "soul.body", name: "Personality", description: "Markdown personality body of SOUL.md. Limited to \(SoulStore.bodyTokenLimit) tokens (each CJK character counts 1, each other word counts 1).",
                        schema: .plainString,
                        read: { .string(loadSoul().body) },
                        write: { value in
                            let body = value.stringValue ?? ""
                            if case let .overLimit(count, cap) = SoulStore.isOverLimit(body) {
                                throw ConfigError.invalidValue("soul.body is \(count) tokens; the limit is \(cap)")
                            }
                            try editSoul { $0.body = body }
                        }),
        ]
    }

    private static func writeSoulIcon(_ raw: String) throws {
        let value = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if value.isEmpty {
            try editSoul { $0.metadata.icon = "" }
            return
        }
        if SoulIconImage.isDataURI(value) {
            guard value.count <= SoulIconSource.maxStoredChars else {
                throw ConfigError.invalidValue("stored image is \(value.count) characters; the limit is \(SoulIconSource.maxStoredChars)")
            }
            try editSoul { $0.metadata.icon = value }
            return
        }
        if SoulIconSource.looksLikeImageSource(value) {
            throw ConfigError.invalidValue("image source was not resolved before the write")
        }
        guard value.count == 1 else {
            throw ConfigError.invalidValue("soul.icon must be exactly one emoji or an image source")
        }
        try editSoul { $0.metadata.icon = value }
    }

    // MARK: - session (the active chat)

    private static let thinkingLevels = ThinkingLevel.allCases.map(\.rawValue)

    private static func requireActiveSession() throws -> String {
        guard let id = AIChatViewModel.activeSessionId, !id.isEmpty else {
            throw ConfigError.invalidValue("no chat is active; open a chat first")
        }
        return id
    }

    private static func bindingText(_ source: SessionModelSource?) -> String {
        switch source {
        case .directEntry?: return "entry:" + store.normalizeEntryRef(source!.preferredReference)
        case .group(let groupId, _)?: return "group:" + groupId
        case nil: return ""
        }
    }

    private static func parseBinding(_ text: String) throws -> SessionModelSource {
        if text.hasPrefix("entry:") {
            let ref = String(text.dropFirst("entry:".count))
            guard let entry = store.entry(for: store.normalizeEntryRef(ref)) else {
                throw ConfigError.invalidValue("model entry '\(ref)' does not exist")
            }
            return .directEntry(modelEntryId: entry.id)
        }
        if text.hasPrefix("group:") {
            let id = String(text.dropFirst("group:".count))
            guard let group = store.group(for: id) else { throw ConfigError.invalidValue("group '\(id)' does not exist") }
            return .group(groupId: group.id, resolvedEntryId: group.memberEntryIds.first ?? "")
        }
        throw ConfigError.invalidValue("expected \"\", \"entry:<entryId>\" or \"group:<groupId>\"")
    }

    private static var session: [ConfigField] {
        [
            ConfigField(path: "session.thinkingLevel", name: "Thinking level",
                        description: "Thinking level of the chat that is currently open. null when no chat is open.",
                        schema: .oneOf(thinkingLevels),
                        read: {
                            guard let id = AIChatViewModel.activeSessionId else { return .null }
                            return .string((store.inferenceConfig(for: id)?.thinkingLevel ?? .off).rawValue)
                        },
                        write: { value in
                            let id = try requireActiveSession()
                            guard let level = ThinkingLevel(rawValue: value.stringValue ?? "") else {
                                throw ConfigError.invalidValue("must be one of: " + thinkingLevels.joined(separator: ", "))
                            }
                            var config = store.inferenceConfig(for: id) ?? SessionInferenceConfig()
                            config.thinkingLevel = level
                            store.setInferenceConfig(config, for: id)
                        }),
            ConfigField(path: "session.primaryModel", name: "Chat model",
                        description: "Model of the open chat: \"entry:<entryId>\", \"group:<groupId>\", or \"\" to unbind.",
                        schema: .string(max: 200), risk: .sensitive,
                        read: {
                            guard let id = AIChatViewModel.activeSessionId else { return .string("") }
                            return .string(bindingText(store.binding(for: id)?.primarySource))
                        },
                        write: { value in
                            let id = try requireActiveSession()
                            let text = value.stringValue ?? ""
                            if text.isEmpty { store.removeBinding(for: id); return }
                            let source = try parseBinding(text)
                            let sub = store.binding(for: id)?.subModelSource
                            store.setBinding(SessionModelBinding(sessionId: id, primarySource: source, subModelSource: sub), for: id)
                        }),
            ConfigField(path: "session.subModel", name: "Chat sub-model",
                        description: "Sub-model of the open chat, same format as session.primaryModel. Needs a primary binding; \"\" clears it.",
                        schema: .string(max: 200), risk: .sensitive,
                        read: {
                            guard let id = AIChatViewModel.activeSessionId else { return .string("") }
                            return .string(bindingText(store.binding(for: id)?.subModelSource))
                        },
                        write: { value in
                            let id = try requireActiveSession()
                            guard var binding = store.binding(for: id) else {
                                throw ConfigError.invalidValue("set session.primaryModel before the sub-model")
                            }
                            let text = value.stringValue ?? ""
                            binding.subModelSource = text.isEmpty ? nil : try parseBinding(text)
                            store.setBinding(binding, for: id)
                        }),
        ]
    }

    // MARK: - Read-only aggregates

    private static var aggregates: [ConfigField] {
        [
            .readOnly("providers", "Providers", "All provider instances (no credentials).", schema: .json) {
                .array(store.instances.map(ConfigSummaries.provider))
            },
            .readOnly("models", "Models", "All model entries across providers.", schema: .json) {
                .array(store.modelEntries.map(ConfigSummaries.model))
            },
            .readOnly("groups", "Model groups", "All model groups with their members.", schema: .json) {
                .array(store.modelGroups.map(ConfigSummaries.group))
            },
            .readOnly("envvars", "Environment variables", "Environment variable names and notes. Values are never included.", schema: .json) {
                .array(EnvVarStore.shared.entries.map(ConfigSummaries.envVar))
            },
            .readOnly("thinkingrules", "Thinking rules", "Custom and built-in thinking rules per provider.", schema: .json) {
                .array(ConfigSummaries.thinkingRules())
            },
        ]
    }

    // MARK: - Provider-adjacent flat fields

    private static var providerAdjacent: [ConfigField] {
        var fields: [ConfigField] = [
            ConfigField(path: "envvars.privacyMode", name: "Environment privacy mode",
                        description: "Mask environment-variable values from the model's context.",
                        schema: .bool, risk: .sensitive,
                        read: { .bool(EnvVarPrivacyStore.isEnabled()) },
                        write: { EnvVarPrivacyStore.shared.enabled = $0.boolValue ?? true }),
        ]
        // Order fields exist for providers present now; later providers get one next launch.
        for instance in store.instances {
            let id = instance.id
            fields.append(ConfigField(
                path: "thinkingrules.\(id).order", name: "Thinking rule order (\(instance.label))",
                description: "Order of \(instance.label)'s custom thinking rules (first match wins). Must be a permutation of the current rule ids.",
                schema: .array(.plainString), risk: .sensitive,
                read: { .array(ThinkingRuleCache.shared.rules(for: id).map { .string($0.id) }) },
                write: { value in try ConfigCollections.reorderThinkingRules(instanceId: id, value) }))
        }
        return fields
    }

    // MARK: - defaults

    private static func groupDefault(_ path: String, _ name: String, get: @escaping @MainActor () -> String?,
                                     set: @escaping @MainActor (String?) -> Void) -> ConfigField {
        ConfigField(path: path, name: name, description: "\(name) group id for new chats; \"\" clears it.",
                    schema: .string(max: 200), risk: .sensitive,
                    read: { .string(get() ?? "") },
                    write: { value in
                        let id = value.stringValue ?? ""
                        if id.isEmpty { set(nil); return }
                        guard store.group(for: id) != nil else { throw ConfigError.invalidValue("group '\(id)' does not exist") }
                        set(id)
                    })
    }

    private static var defaults: [ConfigField] {
        let logger = AppLogger(category: "SenkoConfig")
        return [
            groupDefault("defaults.primaryGroup", "Default primary",
                         get: { store.defaultPrimaryGroupId }, set: { store.defaultPrimaryGroupId = $0 }),
            groupDefault("defaults.subGroup", "Default sub",
                         get: { store.defaultSubGroupId }, set: { store.defaultSubGroupId = $0 }),
            ConfigField(path: "defaults.agentLoopEntries", name: "Agent loop models",
                        description: "Model entry ids the agent may call as tools. Unknown ids are dropped on write.",
                        schema: .array(.plainString), risk: .sensitive,
                        read: {
                            .array(store.agentLoopModelEntryIds.compactMap { store.entry(for: $0)?.id }.map(ConfigValue.string))
                        },
                        write: { value in
                            var kept: [String] = []
                            for ref in (value.arrayValue ?? []).compactMap(\.stringValue) {
                                guard let id = store.entry(for: store.normalizeEntryRef(ref))?.id else {
                                    logger.warning("[senko-config] defaults.agentLoopEntries: dropping unknown entry \(ref)")
                                    continue
                                }
                                if !kept.contains(id) { kept.append(id) }
                            }
                            store.agentLoopModelEntryIds = kept
                        }),
            ConfigField(path: "defaults.agentLoopGroups", name: "Agent loop groups",
                        description: "Model group ids the agent may call as tools. Unknown ids are dropped on write.",
                        schema: .array(.plainString), risk: .sensitive,
                        read: { .array(store.agentLoopGroupIds.filter { store.group(for: $0) != nil }.map(ConfigValue.string)) },
                        write: { value in
                            var kept: [String] = []
                            for id in (value.arrayValue ?? []).compactMap(\.stringValue) {
                                guard store.group(for: id) != nil else {
                                    logger.warning("[senko-config] defaults.agentLoopGroups: dropping unknown group \(id)")
                                    continue
                                }
                                if !kept.contains(id) { kept.append(id) }
                            }
                            store.agentLoopGroupIds = kept
                        }),
        ]
    }

    // MARK: - sync

    /// Config path segment for each upload category; three keep legacy names.
    static func syncPathName(_ category: UploadPolicy.Category) -> String {
        switch category {
        case .chatSessions: return "sessions"
        case .sessionFiles: return "files"
        case .envVars: return "environments"
        default: return category.rawValue
        }
    }

    private static var syncEnabled: Bool {
        UserDefaults.standard.object(forKey: "cloudSync.v2.enabled") as? Bool ?? true
    }

    private static var sync: [ConfigField] {
        var fields: [ConfigField] = [
            ConfigField(path: "sync.enabled", name: "iCloud sync", description: "Turn iCloud sync on or off.",
                        schema: .bool, risk: .sensitive,
                        read: { .bool(syncEnabled) },
                        write: { SyncV2Bootstrap.setEnabled($0.boolValue ?? true) }),
        ]
        for category in UploadPolicy.Category.allCases {
            fields.append(.bool("sync.\(syncPathName(category))", "Sync \(category.displayName)",
                                "Upload \(category.displayName) to iCloud.", key: category.defaultsKey, default: true))
        }
        fields += [
            .int("sync.maxFileSize", "Max synced file size", "Largest session file (bytes) this device uploads.",
                 key: UploadPolicy.maxFileSizeKey, default: 1024 * 1024, min: 0, max: 100_000_000),
            .readOnly("sync.status", "Sync status", "running, stopped, or disabled.", schema: .plainString) {
                guard syncEnabled else { return .string("disabled") }
                return .string(SyncCore.shared.isRunning ? "running" : "stopped")
            },
            .readOnly("sync.engine", "Sync engine", "Sync engine version.", schema: .plainString) { .string("v2") },
        ]
        let supported = ProcessInfo.processInfo.isOperatingSystemAtLeast(
            OperatingSystemVersion(majorVersion: 17, minorVersion: 0, patchVersion: 0))
        return supported ? fields : fields.map { $0.unavailable("iCloud sync requires iOS 17 or later") }
    }

    // MARK: - rootfs-mirror

    private static var rootfsMirror: [ConfigField] {
        ["alpine", "pip", "npm"].map {
            .string("rootfs-mirror.\($0)", "\($0) mirror", "Package mirror for \($0); \"\" uses the built-in default.",
                    key: "mirror.selected.\($0)", default: "", maxLength: 256)
        }
    }

    // MARK: - system

    private static var system: [ConfigField] {
        [
            .readOnly("system.containerId", "Container id", "App data container UUID.", schema: .plainString) {
                .string(URL(fileURLWithPath: NSHomeDirectory()).lastPathComponent)
            },
            .readOnly("system.rootfsDataPath", "Rootfs data path", "Host path of the Linux rootfs storage.", schema: .plainString) {
                .string(RootfsManager.shared.storagePath.path)
            },
            .readOnly("system.mountedSession", "Mounted session", "Most recently prepared session id, or \"\".", schema: .plainString) {
                .string(ExecutionCoordinator.mountedSessionIdSnapshot ?? "")
            },
        ]
    }

    // MARK: - appearance / chat / files / browser / speech / background / logs

    private static let fontScales = FontScaleLevel.allCases.map(fontScaleName)

    private static func fontScaleName(_ level: FontScaleLevel) -> String {
        switch level {
        case .xSmall: "xSmall"
        case .small: "small"
        case .default: "default"
        case .medium: "medium"
        case .large: "large"
        case .extraLarge: "extraLarge"
        }
    }

    private static func fontScale(_ path: String, _ name: String, _ description: String,
                                  key: String, set: @escaping @MainActor (FontScaleLevel) -> Void) -> ConfigField {
        ConfigField(path: path, name: name, description: description, schema: .oneOf(fontScales),
                    read: {
                        let raw = (UserDefaults.standard.object(forKey: key) as? NSNumber)?.intValue ?? 0
                        return .string(fontScaleName(FontScaleLevel(rawValue: raw) ?? .default))
                    },
                    write: { value in
                        guard let level = FontScaleLevel.allCases.first(where: { fontScaleName($0) == value.stringValue }) else {
                            throw ConfigError.invalidValue("must be one of: " + fontScales.joined(separator: ", "))
                        }
                        set(level)
                    })
    }

    private static var appearance: [ConfigField] {
        [
            .indexedChoice("appearance.theme", "Theme", "Light, dark or follow the system.",
                           key: "appearanceMode", cases: ["system", "light", "dark"]),
            .indexedChoice("appearance.appIcon", "App icon", "Home Screen icon variant.",
                           key: "appIconMode", cases: ["auto", "light", "dark", "legacy_light", "legacy_dark", "senko"]),
            .string("appearance.language", "App language", "App language code; \"\" follows the system.",
                    key: "appLanguage", default: "", maxLength: 16),
            .indexedChoice("appearance.launchScreen", "Launch screen", "Screen shown at launch.",
                           key: "launchScreen", cases: ["auto", "last", "new", "home"]),
            fontScale("appearance.appFontSize", "App text size", "Relative size of general app text.",
                      key: "fontSettings.appBaseScale") { FontSettings.shared.appBaseScale = $0 },
        ]
    }

    private static var chat: [ConfigField] {
        [
            .indexedChoice("chat.returnKey", "Return key", "What Return does in the composer.",
                           key: "returnKeyBehavior", cases: ["newline", "send"]),
            .bool("chat.keepScreenAwake", "Keep screen awake", "Keep the screen on while a task runs.",
                  key: "keepScreenAwakeDuringTasks", default: false),
            .bool("chat.toolPreview", "Tool previews", "Show previews of tool calls in the chat.",
                  key: "toolPreviewEnabled", default: true),
            .bool("chat.fabOnLeft", "New-chat button on left", "Place the floating new-chat button on the left.",
                  key: "fabOnLeft", default: false),
            .bool("chat.autoFocusAfterReply", "Focus composer after reply", "Focus the composer when a reply finishes.",
                  key: "chat.autoFocusAfterReply", default: true),
            fontScale("chat.inputFontSize", "Composer text size", "Text size in the message composer.",
                      key: "fontSettings.chatInputScale") { FontSettings.shared.chatInputScale = $0 },
            fontScale("chat.messageFontSize", "Message text size", "Text size of chat messages.",
                      key: "fontSettings.messageBaseScale") { FontSettings.shared.messageBaseScale = $0 },
        ]
    }

    private static var files: [ConfigField] {
        [
            .string("files.sortKey", "Sort by", "File browser sort key.", key: "fileBrowser.sortKey", default: "name", maxLength: nil),
            .bool("files.sortAscending", "Ascending", "Sort the file browser ascending.", key: "fileBrowser.sortAscending", default: true),
            .bool("files.foldersFirst", "Folders first", "List folders before files.", key: "fileBrowser.foldersFirst", default: true),
        ]
    }

    private static var browser: [ConfigField] {
        [
            .choice("browser.uaProfile", "User agent", "Browser user-agent profile.", key: "BrowserUserAgentProfile",
                    cases: ["mobile_safari", "desktop_safari", "custom"], default: "mobile_safari"),
            .string("browser.customUA", "Custom user agent", "User agent used when uaProfile is custom.",
                    key: "BrowserCustomUserAgentString", default: "", maxLength: 1024),
            .int("browser.viewportWidth", "Viewport width", "Custom viewport width in points; 0 turns it off.",
                 key: "BrowserCustomViewportWidth", default: 0, min: 0, max: 4096),
            .int("browser.viewportHeight", "Viewport height", "Custom viewport height in points; 0 turns it off.",
                 key: "BrowserCustomViewportHeight", default: 0, min: 0, max: 4096),
        ]
    }

    private static var speech: [ConfigField] {
        [
            .bool("speech.backgroundEnabled", "Speak in background", "Keep reading replies aloud in the background.",
                  key: "backgroundSpeakEnabled", default: false),
            .double("speech.rate", "Speech rate", "Read-aloud rate.", key: "speechRate", default: 0.5, min: 0, max: 1),
            .double("speech.pitch", "Speech pitch", "Read-aloud pitch.", key: "speechPitch", default: 1.0, min: 0.5, max: 2),
            .double("speech.volume", "Speech volume", "Read-aloud volume.", key: "speechVolume", default: 1.0, min: 0, max: 1),
            .string("speech.voiceEn", "English voice", "Voice identifier for English; \"\" uses the default.",
                    key: "speechVoiceEn", default: "", maxLength: 256),
            .string("speech.voiceZh", "Chinese voice", "Voice identifier for Chinese; \"\" uses the default.",
                    key: "speechVoiceZh", default: "", maxLength: 256),
            .string("speech.recognitionLocale", "Dictation locale", "Speech recognition locale; \"\" uses the default.",
                    key: "savedLocaleKey", default: "", maxLength: 32),
        ]
    }

    private static var background: [ConfigField] {
        let liveActivity = ConfigField(
            path: "background.liveActivity", name: "Live Activity",
            description: "Show running tasks on the Lock Screen and Dynamic Island.", schema: .bool,
            read: { .bool(UserDefaults.standard.object(forKey: "liveActivityEnabled") as? Bool ?? true) },
            write: { BackgroundKeepAliveManager.shared.liveActivityEnabled = $0.boolValue ?? true })
        return [
            .bool("background.enhanced", "Enhanced background", "Use enhanced background execution.",
                  key: "enhancedBackgroundExecution", default: false, risk: .sensitive),
            .bool("background.notifications", "Background notifications", "Notify when background tasks finish.",
                  key: "backgroundNotificationsEnabled", default: true),
            .bool("background.locationTracking", "Location keep-alive", "Use location updates to stay alive in the background.",
                  key: "locationTrackingEnabled", default: false, risk: .sensitive),
            AgentLiveActivityManager.isLiveActivitySupported
                ? liveActivity : liveActivity.unavailable("Live Activities are not supported on this device"),
        ]
    }

    private static var logs: [ConfigField] {
        [ConfigField(path: "logs.enabled", name: "Logging", description: "Write the app's diagnostic log.", schema: .bool,
                     read: { .bool(UserDefaults.standard.bool(forKey: "loggingEnabled")) },
                     write: { LoggingManager.shared.isEnabled = $0.boolValue ?? false })]
    }

    private static var permissions: [ConfigField] {
        [.readOnly("permissions.senkoConfig.enabled", "Allow senko-config",
                   "Master switch for senko-config. Readable here; only the user can change it.",
                   schema: .bool, risk: .destructive,
                   note: "the senko-config master switch can only be changed by the user in Settings › Permissions (senko://settings/permissions)") {
            .bool(SenkoConfigPermissionStore.isEnabled())
        }]
    }
}
