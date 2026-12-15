#if DEBUG
import Foundation
import UIKit

private final class SnapshotStore<Value> {
    private let lock=NSLock()
    private var sequence=0
    private var values:[Value]=[]
    private var enabled=false
    private var generation=0
    let capacity:Int
    let prefix:String
    init(capacity:Int,prefix:String){self.capacity=capacity;self.prefix=prefix}
    var isEnabled:Bool {
        get{lock.withLock{enabled}}
        set{lock.withLock{enabled=newValue;if !newValue{generation &+= 1;values.removeAll()}}}
    }
    func captureToken()->Int?{lock.withLock{enabled ? generation : nil}}
    func appendCaptured(_ value:Value,token:Int){lock.withLock{guard enabled,generation==token else{return};values.append(value);if values.count>capacity{values.removeFirst(values.count-capacity)}}}
    func nextID()->String{lock.withLock{sequence+=1;return "\(prefix)-\(sequence)"}}
    func append(_ value:Value){lock.withLock{values.append(value);if values.count>capacity{values.removeFirst(values.count-capacity)}}}
    func snapshot()->[Value]{lock.withLock{values}}
    func clear(){lock.withLock{values.removeAll()}}
}
private func snapshotDictionary<T:Encodable>(_ value:T)->[String:Any]? {
    guard let data=try? JSONEncoder().encode(value) else{return nil}
    return (try? JSONSerialization.jsonObject(with:data)) as? [String:Any]
}
private func snapshotPreview(_ text:String)->String{text.replacingOccurrences(of:"\n",with:"⏎")}
private func snapshotPointer(_ value:AnyObject)->String{String(format:"%p",Int(bitPattern:Unmanaged.passUnretained(value).toOpaque()))}
@MainActor private func snapshotImage(_ view:UIView)->Data? {
    let size=view.bounds.size
    guard size.width.isFinite,size.height.isFinite,size.width>0,size.height>0,size.width<=8192,size.height<=8192,size.width*size.height<=16_000_000 else{return nil}
    let format=UIGraphicsImageRendererFormat();format.scale=1
    return UIGraphicsImageRenderer(size:size,format:format).pngData { _ in
        view.drawHierarchy(in:CGRect(origin:.zero,size:size),afterScreenUpdates:false)
    }
}
@MainActor private func snapshotDescendants(_ view:UIView)->[UIView] {
    var pending=[view];var result:[UIView]=[];var seen=Set<ObjectIdentifier>()
    while let current=pending.popLast(),result.count<5000 {
        guard seen.insert(ObjectIdentifier(current)).inserted else{continue}
        result.append(current);pending.append(contentsOf:current.subviews)
    }
    return result
}

final class MarkdownSnapshotCollector {
    static let shared=MarkdownSnapshotCollector()
    private let store=SnapshotStore<Snapshot>(capacity:64,prefix:"md")
    static var isEnabled:Bool{get{shared.store.isEnabled}set{shared.store.isEnabled=newValue}}
    struct RectDesc:Encodable{let x:Double;let y:Double;let w:Double;let h:Double;init(_ rect:CGRect){x=rect.minX;y=rect.minY;w=rect.width;h=rect.height}}
    struct SizeDesc:Encodable{let w:Double;let h:Double;init(_ size:CGSize){w=size.width;h=size.height}}
    struct EdgeInsetsDesc:Encodable{let top:Double;let left:Double;let bottom:Double;let right:Double;init(_ value:UIEdgeInsets){top=value.top;left=value.left;bottom=value.bottom;right=value.right}}
    struct ClosedIntRange:Encodable{let lower:Int;let upper:Int;init(_ range:NSRange){lower=range.location;upper=range.location+range.length}}
    struct AttachmentInfo:Encodable {
        let kind:String;let charRange:ClosedIntRange;let glyphRange:ClosedIntRange?
        let boundingRect:RectDesc?;let lineFragmentRect:RectDesc?;let attachmentBoundsOwnQuery:RectDesc?
        let glyphProperty:Int?;let attachmentViewFrame:RectDesc?;let attachmentViewType:String?
    }
    struct TextRunInfo:Encodable{let charRange:ClosedIntRange;let preview:String;let font:String?;let hasParagraphStyle:Bool}
    struct ContainerInfo:Encodable {
        let textContainerSize:SizeDesc;let textContainerInset:EdgeInsetsDesc;let lineFragmentPadding:Double
        let usedRect:RectDesc;let numberOfGlyphs:Int;let numberOfLineFragments:Int
    }
    struct Snapshot:Encodable {
        let id:String;let timestamp:Double;let phase:String;let messageId:String?
        let textViewPointer:String;let textViewIsMeasureView:Bool
        let bounds:RectDesc;let frame:RectDesc;let intrinsicContentSize:SizeDesc?;let contentSize:SizeDesc?
        let textStorageLen:Int;let markdownPreview:String;let markdownTail:String;let container:ContainerInfo
        let attachments:[AttachmentInfo];let textRuns:[TextRunInfo];let inWindow:Bool
        let sizeThatFitsResult:SizeDesc?;let imagePNGBase64:String?;let imagePNGBytes:Int
    }
    func append(_ snapshot:Snapshot){store.append(snapshot)}
    func nextId()->String{store.nextID()}
    func clear(){store.clear()}
    func listBrief()->[[String:Any]]{store.snapshot().map{snapshot in
        ["id":snapshot.id,"timestamp":snapshot.timestamp,"phase":snapshot.phase,"messageId":snapshot.messageId as Any? ?? NSNull(),
         "textViewPointer":snapshot.textViewPointer,"isMeasureView":snapshot.textViewIsMeasureView,"boundsW":snapshot.bounds.w,"boundsH":snapshot.bounds.h,
         "textStorageLen":snapshot.textStorageLen,"markdownPreview":snapshot.markdownPreview,"attachmentCount":snapshot.attachments.count,"imagePNGBytes":snapshot.imagePNGBytes]
    }}
    func getFull(id:String)->[String:Any]?{store.snapshot().first{$0.id==id}.flatMap(snapshotDictionary)}

    @MainActor static func captureIfEnabled(textView:UITextView,phase:String,messageId:String?,isMeasureView:Bool,sizeThatFitsResult:CGSize?=nil){
        guard let token=shared.store.captureToken() else{return}
        let metrics=collect(textView)
        let text=textView.textStorage.string
        let image=snapshotImage(textView)
        guard isEnabled else{return}
        shared.store.appendCaptured(Snapshot(id:shared.nextId(),timestamp:Date().timeIntervalSince1970,phase:phase,messageId:messageId,
            textViewPointer:snapshotPointer(textView),textViewIsMeasureView:isMeasureView,bounds:RectDesc(textView.bounds),frame:RectDesc(textView.frame),
            intrinsicContentSize:SizeDesc(textView.intrinsicContentSize),contentSize:SizeDesc(textView.contentSize),textStorageLen:textView.textStorage.length,
            markdownPreview:snapshotPreview(String(text.prefix(200))),markdownTail:snapshotPreview(String(text.suffix(100))),container:metrics.0,attachments:metrics.1,textRuns:metrics.2,inWindow:textView.window != nil,
            sizeThatFitsResult:sizeThatFitsResult.map(SizeDesc.init),imagePNGBase64:image?.base64EncodedString(),imagePNGBytes:image?.count ?? 0),token:token)
    }

    @MainActor fileprivate static func collect(_ text:UITextView)->(ContainerInfo,[AttachmentInfo],[TextRunInfo]){
        // This Debug diagnostic intentionally uses TextKit 1's glyph APIs,
        // including the established compatibility transition for TextKit 2 views.
        let manager:NSLayoutManager?=text.layoutManager
        manager?.ensureLayout(for:text.textContainer)
        let glyphCount=manager?.numberOfGlyphs ?? 0
        var fragments=0
        if let manager {
            var cursor=0
            while cursor<min(glyphCount,manager.firstUnlaidGlyphIndex()) {
                var range=NSRange()
                _=manager.lineFragmentUsedRect(forGlyphAt:cursor,effectiveRange:&range,withoutAdditionalLayout:true)
                guard range.length>0,range.location<=cursor,NSMaxRange(range)>cursor else{break}
                cursor=NSMaxRange(range);fragments+=1
            }
        }
        let used=manager?.usedRect(for:text.textContainer) ?? text.textLayoutManager?.usageBoundsForTextContainer ?? .zero
        let container=ContainerInfo(textContainerSize:SizeDesc(text.textContainer.size),textContainerInset:EdgeInsetsDesc(text.textContainerInset),
            lineFragmentPadding:text.textContainer.lineFragmentPadding,usedRect:RectDesc(used),numberOfGlyphs:glyphCount,numberOfLineFragments:fragments)
        var attachments:[AttachmentInfo]=[];var runs:[TextRunInfo]=[]
        let views=snapshotDescendants(text).filter{$0 !== text}
        text.textStorage.enumerateAttribute(.font,in:NSRange(location:0,length:text.textStorage.length)){value,range,stop in
            let font=value as? UIFont
            let paragraph=range.location<text.textStorage.length ? text.textStorage.attribute(.paragraphStyle,at:range.location,effectiveRange:nil) : nil
            runs.append(TextRunInfo(charRange:ClosedIntRange(range),preview:snapshotPreview(String((text.textStorage.string as NSString).substring(with:range).prefix(60))),
                                    font:font.map{"\($0.fontName)@"+String(format:"%g",Double($0.pointSize))},hasParagraphStyle:paragraph != nil))
            if runs.count == 32 { stop.pointee = true }
        }
        text.textStorage.enumerateAttributes(in:NSRange(location:0,length:text.textStorage.length)){attributes,range,_ in
            guard let attachment=attributes[.attachment] as? NSTextAttachment else{return}
            var glyphRange:NSRange?;var bounds:CGRect?;var fragment:CGRect?;var property:Int?
            if let manager {
                let glyphs=manager.glyphRange(forCharacterRange:range,actualCharacterRange:nil)
                if glyphs.location != NSNotFound,NSMaxRange(glyphs)<=min(glyphCount,manager.firstUnlaidGlyphIndex()),glyphs.length>0 {
                    glyphRange=glyphs;bounds=manager.boundingRect(forGlyphRange:glyphs,in:text.textContainer)
                    fragment=manager.lineFragmentRect(forGlyphAt:glyphs.location,effectiveRange:nil,withoutAdditionalLayout:true)
                    property=Int(manager.propertyForGlyph(at:glyphs.location).rawValue)
                }
            }
            let target=bounds?.offsetBy(dx:text.textContainerInset.left,dy:text.textContainerInset.top)
            let hosted=target.flatMap { target -> UIView? in
                let center=CGPoint(x:target.midX,y:target.midY)
                let enclosing=views.filter{$0.convert($0.bounds,to:text).contains(center)}
                return (enclosing.isEmpty ? views : enclosing).min { a,b in
                    let ar=a.convert(a.bounds,to:text),br=b.convert(b.bounds,to:text)
                    return hypot(ar.midX-target.midX,ar.midY-target.midY)<hypot(br.midX-target.midX,br.midY-target.midY)
                }
            }
            attachments.append(AttachmentInfo(kind:NSStringFromClass(type(of:attachment)),charRange:ClosedIntRange(range),glyphRange:glyphRange.map(ClosedIntRange.init),
                boundingRect:bounds.map(RectDesc.init),lineFragmentRect:fragment.map(RectDesc.init),attachmentBoundsOwnQuery:RectDesc(attachment.attachmentBounds(for:text.textContainer,proposedLineFragment:fragment ?? .zero,glyphPosition:bounds?.origin ?? .zero,characterIndex:range.location)),glyphProperty:property,
                attachmentViewFrame:hosted.map{RectDesc($0.convert($0.bounds,to:text))},attachmentViewType:hosted.map{NSStringFromClass(type(of:$0))}))
        }
        return (container,attachments,runs)
    }
}

final class MessageListSnapshotCollector {
    static let shared=MessageListSnapshotCollector()
    private let store=SnapshotStore<Snapshot>(capacity:128,prefix:"ml")
    static var isEnabled:Bool{get{shared.store.isEnabled}set{shared.store.isEnabled=newValue}}
    struct AttachmentEntry:Encodable {
        let kind:String;let charRange:MarkdownSnapshotCollector.ClosedIntRange;let boundingRect:MarkdownSnapshotCollector.RectDesc?;let glyphProperty:Int?
        let subviewFrame:MarkdownSnapshotCollector.RectDesc?;let subviewType:String?;let subviewPointer:String?
    }
    struct CellEntry:Encodable {
        let cellType:String;let cellPointer:String;let cellFrame:MarkdownSnapshotCollector.RectDesc;let indexPath:[Int]?
        let textViewPointer:String?;let textViewFrame:MarkdownSnapshotCollector.RectDesc?;let textViewBounds:MarkdownSnapshotCollector.RectDesc?
        let textStorageLen:Int?;let textContainerSize:MarkdownSnapshotCollector.SizeDesc?;let usedRect:MarkdownSnapshotCollector.RectDesc?
        let attachments:[AttachmentEntry];let markdownPreview:String?
    }
    struct Snapshot:Encodable {
        let id:String;let timestamp:Double;let trigger:String;let triggerDetail:String?;let collectionViewPointer:String?
        let collectionViewBounds:MarkdownSnapshotCollector.RectDesc?;let collectionViewContentOffset:MarkdownSnapshotCollector.SizeDesc?
        let collectionViewContentSize:MarkdownSnapshotCollector.SizeDesc?;let cells:[CellEntry];let imagePNGBase64:String?;let imagePNGBytes:Int
    }
    func append(_ snapshot:Snapshot){store.append(snapshot)}
    func nextId()->String{store.nextID()}
    func clear(){store.clear()}
    func listBrief()->[[String:Any]]{store.snapshot().map { snapshot in
        ["id":snapshot.id,"timestamp":snapshot.timestamp,"trigger":snapshot.trigger,"triggerDetail":snapshot.triggerDetail as Any? ?? NSNull(),
         "cellCount":snapshot.cells.count,"collectionContentOffsetY":snapshot.collectionViewContentOffset?.h as Any? ?? NSNull(),"imagePNGBytes":snapshot.imagePNGBytes]
    }}
    func getFull(id:String)->[String:Any]?{store.snapshot().first{$0.id==id}.flatMap(snapshotDictionary)}
    @MainActor static func captureIfEnabled(from anyView:UIView?,trigger:String,triggerDetail:String?=nil){
        guard isEnabled else{return}
        var ancestor=anyView
        while let current=ancestor {
            if let collection=current as? UICollectionView {capture(collection,trigger:trigger,detail:triggerDetail);return}
            ancestor=current.superview
        }
        if let view=anyView,let collection=snapshotDescendants(view).first(where:{$0 is UICollectionView}) as? UICollectionView {capture(collection,trigger:trigger,detail:triggerDetail)}
    }
    @MainActor static func captureManually(collectionView:UICollectionView){guard isEnabled else{return};capture(collectionView,trigger:"manual",detail:nil)}
    @MainActor private static func capture(_ collection:UICollectionView,trigger:String,detail:String?){
        typealias M=MarkdownSnapshotCollector
        guard let token=shared.store.captureToken() else{return}
        let cells=collection.visibleCells.map { cell -> CellEntry in
            let text=snapshotDescendants(cell).compactMap{$0 as? UITextView}.max{ $0.textStorage.length<$1.textStorage.length }
            let metrics=text.map(M.collect)
            let index=collection.indexPath(for:cell)
            let attachments:[AttachmentEntry]=metrics?.1.map { item -> AttachmentEntry in
                let hosted:UIView? = text.flatMap { text in
                    guard let frame=item.attachmentViewFrame else{return nil}
                    let expected=CGRect(x:frame.x,y:frame.y,width:frame.w,height:frame.h)
                    return snapshotDescendants(text).first { $0 !== text && NSStringFromClass(type(of:$0)) == item.attachmentViewType && $0.convert($0.bounds,to:text) == expected }
                }
                return AttachmentEntry(kind:item.kind,charRange:item.charRange,boundingRect:item.boundingRect,glyphProperty:item.glyphProperty,
                                subviewFrame:item.attachmentViewFrame,subviewType:item.attachmentViewType,subviewPointer:hosted.map(snapshotPointer))
            } ?? []
            return CellEntry(cellType:NSStringFromClass(type(of:cell)),cellPointer:snapshotPointer(cell),cellFrame:M.RectDesc(cell.frame),indexPath:index.map{[$0.section,$0.item]},
                textViewPointer:text.map(snapshotPointer),textViewFrame:text.map{M.RectDesc($0.frame)},textViewBounds:text.map{M.RectDesc($0.bounds)},
                textStorageLen:text?.textStorage.length,textContainerSize:metrics?.0.textContainerSize,usedRect:metrics?.0.usedRect,attachments:attachments,
                markdownPreview:text.map{snapshotPreview(String($0.textStorage.string.prefix(200)))})
        }
        let image=snapshotImage(collection)
        guard isEnabled else{return}
        shared.store.appendCaptured(Snapshot(id:shared.nextId(),timestamp:Date().timeIntervalSince1970,trigger:trigger,triggerDetail:detail,collectionViewPointer:snapshotPointer(collection),
            collectionViewBounds:M.RectDesc(collection.bounds),collectionViewContentOffset:M.SizeDesc(CGSize(width:collection.contentOffset.x,height:collection.contentOffset.y)),
            collectionViewContentSize:M.SizeDesc(collection.contentSize),cells:cells,imagePNGBase64:image?.base64EncodedString(),imagePNGBytes:image?.count ?? 0),token:token)
    }
}
#endif
