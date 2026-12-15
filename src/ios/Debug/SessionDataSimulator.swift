#if DEBUG
import Foundation
import Combine

/// Replays exported conversations without invoking tools, providers, or persistence.
@MainActor final class SessionDataSimulator: ObservableObject {
    enum State:Equatable {case idle,playing,paused,finished}
    enum Scenario:String {case mixed,manyMessages,longContent,toolHeavy,streaming,travelPlanning,healthData}
    struct ParsedMessage {let role:ChatMessageRole;let blocks:[ParsedBlock];let usage:TokenUsage?}
    struct ParsedBlock {let kind:AssistantBlockKind;let content:String;let toolStatus:ToolBlockStatus?}
    @Published var state=State.idle
    @Published var progress=""
    @Published var charsPerTick=20
    @Published var tickInterval:TimeInterval=0.03
    let vm:AIChatViewModel
    private var transcript:[ParsedMessage]=[]
    private var messageIndex=0
    private var blockIndex=0
    private var characterIndex:String.Index?
    private var currentMessage:ChatMessage?
    private var currentBlock:AssistantBlock?
    private var timer:Timer?

    init(){vm=AIChatViewModel()}
    deinit{timer?.invalidate()}

    func loadSessionData(_ json:String){
        guard let data=json.data(using:.utf8),let array=(try? JSONSerialization.jsonObject(with:data)) as? [[String:Any]] else{progress="Failed to parse JSON";return}
        let parsed=array.compactMap { row -> ParsedMessage? in
            guard let roleName=row["role"] as? String,roleName=="user" || roleName=="assistant" else{return nil}
            let role:ChatMessageRole=roleName=="user" ? .user : .assistant
            let parts=row["parts"] as? [[String:Any]] ?? []
            var blocks:[ParsedBlock]=[]
            for part in parts {
                switch part["type"] as? String {
                case "text":blocks.append(ParsedBlock(kind:.text,content:part["text"] as? String ?? "",toolStatus:nil))
                case "thinking":blocks.append(ParsedBlock(kind:.thinking,content:part["thinking"] as? String ?? part["text"] as? String ?? "",toolStatus:nil))
                case "tool_use":
                    let name=part["name"] as? String ?? ""
                    let input=part["input"] as? [String:Any] ?? [:]
                    let data=(try? JSONSerialization.data(withJSONObject:input,options:[.sortedKeys])) ?? Data("{}".utf8)
                    let kind:AssistantBlockKind
                    switch name {
                    case "bash","execute_command":kind = .shellTool(command:input["command"] as? String ?? "")
                    case "read_file":kind = .fileReadTool(path:input["path"] as? String ?? input["file_path"] as? String ?? "")
                    case "write_file","create_file":kind = .fileWriteTool(path:input["path"] as? String ?? input["file_path"] as? String ?? "")
                    case "edit_file":kind = .fileEditTool(path:input["path"] as? String ?? input["file_path"] as? String ?? "")
                    default:kind = .shellTool(command:name)
                    }
                    blocks.append(ParsedBlock(kind:kind,content:String(decoding:data,as:UTF8.self),toolStatus:.success))
                default:break
                }
            }
            if blocks.isEmpty,let content=row["content"] as? String{blocks=[ParsedBlock(kind:.text,content:content,toolStatus:nil)]}
            return ParsedMessage(role:role,blocks:blocks,usage:Self.usage(row["usage"] as? [String:Any]))
        }
        install(parsed)
    }

    func loadBuiltinSample(scenario:Scenario = .mixed){
        if scenario == .travelPlanning || scenario == .healthData {
            let name=scenario == .travelPlanning ? "travel-planning-session" : "test-data-health"
            if let url=resource(name),let json=try? String(contentsOf:url,encoding:.utf8){loadSessionData(json);return}
            let role:ChatMessageRole=scenario == .travelPlanning ? .user : .assistant
            install([ParsedMessage(role:role,blocks:[ParsedBlock(kind:.text,content:"Missing bundled replay fixture: \(name).json",toolStatus:nil)],usage:nil)])
            return
        }
        guard let url=resource("builtin-session-samples"),let data=try? Data(contentsOf:url),
              let document=(try? JSONSerialization.jsonObject(with:data)) as? [String:Any],
              let scenarios=document["scenarios"] as? [String:[[String:Any]]],let rows=scenarios[scenario.rawValue] else{
            progress="Missing bundled replay fixtures";return
        }
        let messages=rows.map{row -> ParsedMessage in
            let role:ChatMessageRole=(row["role"] as? String)=="user" ? .user : .assistant
            var blocks=(row["blocks"] as? [[String:Any]] ?? []).map{block -> ParsedBlock in
                let argument=block["argument"] as? String ?? ""
                let kind:AssistantBlockKind
                switch block["kind"] as? String {
                case "text":kind = .text
                case "thinking":kind = .thinking
                case "shellTool":kind = .shellTool(command:argument)
                case "fileReadTool":kind = .fileReadTool(path:argument)
                case "fileWriteTool":kind = .fileWriteTool(path:argument)
                case "fileEditTool":kind = .fileEditTool(path:argument)
                case "browserTool":kind = .browserTool(action:argument)
                case "readImageTool":kind = .readImageTool(path:argument)
                case "memoryTool":kind = .memoryTool(action:argument)
                default:kind = .info
                }
                let status:ToolBlockStatus?
                switch block["status"] as? String {
                case "success":status = .success
                case "running":status = .running
                case "cancelled":status = .cancelled
                case "failed":status = .failed(message:block["error"] as? String ?? "")
                case "streaming":status = .streaming(bytes:block["bytes"] as? Int ?? 0)
                default:status=nil
                }
                return ParsedBlock(kind:kind,content:block["content"] as? String ?? "",toolStatus:status)
            }
            if role == .user {blocks=[ParsedBlock(kind:.text,content:row["content"] as? String ?? "",toolStatus:nil)]}
            return ParsedMessage(role:role,blocks:blocks,usage:Self.usage(row["usage"] as? [String:Any]))
        }
        install(messages)
    }
    private func resource(_ name:String)->URL? {
        Bundle.main.url(forResource:name,withExtension:"json") ?? Bundle.main.url(forResource:name,withExtension:"json",subdirectory:"TestData")
    }
    private static func usage(_ object:[String:Any]?)->TokenUsage? {
        guard let object else{return nil}
        return TokenUsage(inputTokens:object["input_tokens"] as? Int ?? 0,outputTokens:object["output_tokens"] as? Int ?? 0,
                          cacheCreationTokens:object["cache_creation_tokens"] as? Int ?? 0,cacheReadTokens:object["cache_read_tokens"] as? Int ?? 0)
    }
    private func install(_ messages:[ParsedMessage]){
        timer?.invalidate();timer=nil;transcript=messages;rewind();vm.isProcessing=false;state = .idle
        progress="Loaded \(messages.count) messages"
    }
    private func rewind(){vm.messages.removeAll();messageIndex=0;blockIndex=0;characterIndex=nil;currentMessage=nil;currentBlock=nil}
    func loadAllInstantly(){
        timer?.invalidate();timer=nil;rewind()
        vm.messages=transcript.map { parsed in
            let message:ChatMessage
            if parsed.role == .user {message=ChatMessage(role:.user,content:parsed.blocks.map(\.content).joined(separator:"\n"))}
            else {message=ChatMessage(role:parsed.role,content:"",blocks:parsed.blocks.map{AssistantBlock(kind:$0.kind,content:$0.content,toolStatus:$0.toolStatus)})}
            message.usage=parsed.usage;return message
        }
        messageIndex=transcript.count;state = .finished;vm.isProcessing=false
        progress="Loaded \(transcript.count) messages instantly";vm.forceScrollToBottom.send(())
    }
    func play(){
        guard state != .playing else{return}
        if state == .finished {rewind()}
        state = .playing;vm.isProcessing=true
        let interval=tickInterval.isFinite ? min(0.2,max(0.01,tickInterval)) : 0.03
        let timer=Timer(timeInterval:interval,repeats:true){[weak self] _ in MainActor.assumeIsolated{self?.advance()}}
        self.timer=timer;RunLoop.main.add(timer,forMode:.common)
    }
    func pause(){guard state == .playing else{return};timer?.invalidate();timer=nil;state = .paused}
    func reset(){timer?.invalidate();timer=nil;rewind();state = .idle;vm.isProcessing=false;progress="Reset — \(transcript.count) messages ready"}
    private func advance(){
        guard state == .playing else{return}
        guard messageIndex<transcript.count else{
            timer?.invalidate();timer=nil;state = .finished;vm.isProcessing=false;progress="Finished — \(transcript.count) messages";return
        }
        let parsed=transcript[messageIndex]
        if parsed.role == .user {
            let message=ChatMessage(role:.user,content:parsed.blocks.map(\.content).joined(separator:"\n"));message.usage=parsed.usage
            vm.messages.append(message);messageIndex+=1;vm.scrollToBottomSignal.send(());return
        }
        if currentMessage == nil {
            let message=ChatMessage(role:parsed.role,content:"");message.usage=parsed.usage
            vm.messages.append(message);currentMessage=message
        }
        guard blockIndex<parsed.blocks.count else{messageIndex+=1;blockIndex=0;characterIndex=nil;currentBlock=nil;currentMessage=nil;return}
        let source=parsed.blocks[blockIndex]
        if currentBlock == nil {
            let block=AssistantBlock(kind:source.kind,content:"",toolStatus:source.toolStatus == nil ? nil : .running)
            currentMessage?.blocks.append(block);currentBlock=block;characterIndex=source.content.startIndex
        }
        let start=characterIndex ?? source.content.startIndex
        let end=source.content.index(start,offsetBy:max(1,charsPerTick),limitedBy:source.content.endIndex) ?? source.content.endIndex
        currentBlock?.content.append(contentsOf:source.content[start..<end]);characterIndex=end
        if end == source.content.endIndex {currentBlock?.toolStatus=source.toolStatus;currentBlock=nil;characterIndex=nil;blockIndex+=1}
        progress="Message \(messageIndex+1)/\(transcript.count)";vm.scrollToBottomSignal.send(())
    }
}
#endif
