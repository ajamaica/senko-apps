import Foundation
import PDFKit

/// Runs only in the dedicated QA bundle, through the production model and actor.
@MainActor enum DeckWorkerProof {
    static func check(_ condition: Bool, _ message: String) throws {
        if !condition {throw DeckSession.Failure(message:message)}
    }
    static func run() async throws -> URL {
        let a=DeckModel(), b=DeckModel()
        await a.create("Worker proof A");await b.create("Worker proof B")
        guard let aid=a.snapshot?.projectID, let bid=b.snapshot?.projectID else {throw DeckSession.Failure(message:a.error ?? b.error ?? "Could not create QA projects.")}
        let projects=try await a.worker.list()
        defer {Task {for project in projects where project.id==aid || project.id==bid {try? await a.worker.delete(project)}}}
        await a.command("slide.notes",["text":.string("Project A speaker notes")])
        await b.command("slide.notes",["text":.string("Project B speaker notes")])
        let an=try await a.worker.query("slide.inspect",projectID:aid)
        let bn=try await a.worker.query("slide.inspect",projectID:bid)
        try check(an["notes"].text=="Project A speaker notes" && bn["notes"].text=="Project B speaker notes","Two editor windows crossed project boundaries.")
        let before=try await a.worker.agentRead(aid,action:"inspect")
        let count=before["document"]["slide"]["shapes"].array.count
        let ops:DeckValue = .array([
            .object(["id":.string("insert.textBox"),"params":.object(["text":.string("Assistant 日本語 🙂"),"rect":.array([.number(40),.number(40),.number(600),.number(100)])])]),
            .object(["id":.string("format.bold"),"params":.object([:])]),
            .object(["id":.string("insert.table"),"params":.object(["rows":.number(2),"cols":.number(3),"rect":.array([.number(40),.number(160),.number(300),.number(120)])])]),
            .object(["id":.string("insert.chart"),"params":.object(["type":.string("column"),"rect":.array([.number(380),.number(160),.number(300),.number(250)]),"categories":.array([.string("A"),.string("B"),.string("C")]),"series":.array([.object(["name":.string("Revenue"),"values":.array([.number(10),.number(20),.number(30)])])])])])
        ])
        _ = try await a.worker.agentEdit(aid,revision:UInt64(before["revision"].number),expectedVersion:before["version"].text,ops:ops)
        var rejected=false
        do {_ = try await a.worker.agentEdit(aid,revision:UInt64(before["revision"].number),expectedVersion:before["version"].text,ops:ops)} catch {rejected=error.localizedDescription.contains("stale_revision")}
        try check(rejected,"Assistant stale revision was accepted.")
        await a.refresh()
        try check(a.state["slide"]["shapes"].array.count==count+3,"Assistant changes did not reach the editor.")
        await a.command("edit.undo")
        try check(a.state["slide"]["shapes"].array.count==count,"One undo did not remove the entire assistant batch.")
        await a.command("edit.redo")
        try check(a.state["slide"]["shapes"].array.count==count+3,"Redo did not restore the batch.")
        try check((try await b.worker.query("slide.inspect",projectID:bid))["notes"].text=="Project B speaker notes","Assistant changed another project.")
        let output=try FileManager.default.url(for:.documentDirectory,in:.userDomainMask,appropriateFor:nil,create:true).appendingPathComponent("DeckWorkerProof",isDirectory:true)
        try FileManager.default.createDirectory(at:output,withIntermediateDirectories:true)
        for format in ["pptx","deckcraft","pdf"] {
            let bytes=try await a.worker.agentExport(aid,format:format)
            try check(!bytes.isEmpty,"Empty export: \(format)")
            if format=="pdf" {try check(PDFDocument(data:bytes)?.pageCount==1,"PDFKit could not open the slide PDF.")}
            try bytes.write(to:output.appendingPathComponent("Presentation.\(format)"),options:.atomic)
        }
        let notes=try await a.worker.agentExport(aid,format:"pdf",options:.object(["layout":.object(["kind":.string("notes")])]))
        try check(PDFDocument(data:notes)?.page(at:0)?.string?.contains("Project A speaker notes")==true,"PDF notes text was lost.")
        try notes.write(to:output.appendingPathComponent("Notes.pdf"),options:.atomic)
        await a.command("slide.new", ["layout":.string("blank")])
        await a.command("shape.insert", ["preset":.string("rect")])
        await a.command("shape.line", ["cap":.string("round"),"width":.number(3)])
        let outline=try await a.worker.query("ui.formValues",["id":.string("shape.line")],projectID:aid)
        try check(outline["cap"].text=="round" && outline["width"].number==3,"Native outline sheet lost the current properties.")
        await a.command("slide.go", ["index":.number(0)])
        await a.setView("Reading")
        await a.show("goto",slide:1)
        await a.show("end")
        try check(a.error==nil && !a.presenting && !a.reading && a.viewMode=="Normal" && a.state["document"]["selection"]["slide"].number==1,"Show exit did not restore the last slide in the editor.")
        let report:DeckValue = .object(["projectIsolation":.bool(true),"assistantRevision":.bool(true),"sharedUndoRedo":.bool(true),"pptxNativePdfExport":.bool(true),"pdfNotes":.bool(true),"propertyPrefill":.bool(true),"presenterReturn":.bool(true)])
        try report.data().write(to:output.appendingPathComponent("result.json"),options:.atomic)
        return output
    }
}
