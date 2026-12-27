import SwiftUI
import UIKit

struct DeckExportOptions: View {
    @Bindable var model: DeckModel
    @Environment(\.dismiss) private var dismiss
    @State private var format = "pptx"
    @State private var layout = "slides"
    @State private var scope = "all"
    @State private var first = 1
    @State private var last = 1
    @State private var perPage = 6
    @State private var dpi = 144.0
    @State private var pixels = 1920
    @State private var hidden = false
    @State private var searchable = true
    @State private var frame = true
    @State private var paper = "letter"
    @State private var printing = false
    private var count: Int { max(1, model.state["document"]["slides"].array.count) }
    private var image: Bool { ["png", "jpeg"].contains(format) }
    var body: some View {
        NavigationStack {
            Form {
                Picker("Format", selection:$format) { ForEach(["pptx","potx","ppsx","deckcraft","pdf","png","jpeg","outline"],id:\.self) { Text(label($0)).tag($0) } }
                if format == "pdf" || image {
                    Picker("Slides",selection:$scope) {Text("All slides").tag("all");Text("Current slide").tag("current");Text("Range").tag("range")}
                    if scope == "range" {Stepper("First slide: \(first)",value:$first,in:1...count);Stepper("Last slide: \(last)",value:$last,in:first...max(first,count))}
                    if scope != "current" {Toggle("Include hidden slides",isOn:$hidden)}
                }
                if format == "pdf" {
                    Picker("Layout",selection:$layout) {Text("Slides").tag("slides");Text("Speaker notes").tag("notes");Text("Handouts").tag("handouts")}
                    if layout == "handouts" {Picker("Slides per page",selection:$perPage) {ForEach([1,2,3,4,6,9],id:\.self) {Text("\($0)").tag($0)}}}
                    if layout != "slides" {Picker("Paper",selection:$paper) {Text("US Letter").tag("letter");Text("A4").tag("a4")};Toggle("Frame slides",isOn:$frame)}
                    Stepper("Resolution: \(Int(dpi)) DPI",value:$dpi,in:36...300,step:12)
                    Toggle("Searchable text",isOn:$searchable)
                }
                if image {
                    Stepper("Longest edge: \(pixels) pixels",value:$pixels,in:64...4096,step:64)
                    if scope != "current" {Text("Slide images export together as a ZIP file.").senkoType(.caption).foregroundStyle(SenkoColor.secondary)}
                }
                if let error=model.error {Text(SlidesMessages.shown(error)).senkoType(.headline, plain: true).foregroundStyle(SenkoColor.error)}
                Button("Export", systemImage: "square.and.arrow.up") {Task {await model.export(format,options:options())}}.frame(minHeight:48).disabled(model.busy)
                Button("Print", systemImage: "printer") {
                    printing=true
                    Task {
                        await model.export("pdf",options:pdfOptions())
                        if let url=model.exportURL {
                            model.exportURL=nil
                            let controller=UIPrintInteractionController.shared
                            let info=UIPrintInfo(dictionary:nil);info.jobName=model.title;info.outputType = .general
                            controller.printInfo=info;controller.printingItem=url
                            controller.present(animated:true) { _,_,error in Task { @MainActor in printing=false; if let error {model.error=error.localizedDescription} } }
                        } else {printing=false}
                    }
                }.frame(minHeight:48).disabled(model.busy)
            }.scrollContentBackground(.hidden).background(SenkoColor.paper).senkoNavigationTitle(Text("Export presentation"))
                // style: exception (System alerts, menus and lists: Close in the export sheet's own navigation bar, not the editor's)
                .toolbar {ToolbarItem(placement:.cancellationAction) {Button("Close") {dismiss()}.disabled(model.busy)}}
        }.tint(SenkoColor.ember).interactiveDismissDisabled(model.busy)
            .onAppear {last=count}
            .sheet(isPresented:Binding(get:{model.exportURL != nil && !printing},set:{if !$0 {model.exportURL=nil}})) {if let url=model.exportURL {DeckShare(url:url)}}
    }
    private func label(_ value: String) -> String {
        switch value {
        case "potx": AppLocalized("PowerPoint template")
        case "ppsx": AppLocalized("PowerPoint slide show")
        case "outline": AppLocalized("Text outline")
        case "deckcraft": AppLocalized("Editable DeckCraft")
        default: value.uppercased()
        }
    }
    private func indices()->[DeckValue]? {
        if scope == "current" {return [model.state["document"]["selection"]["slide"]]}
        if scope == "range" {return (first-1..<max(first,last)).filter {hidden || model.state["document"]["slides"].array.indices.contains($0) && !model.state["document"]["slides"].array[$0]["hidden"].flag}.map { .number(Double($0)) }}
        return nil
    }
    private func pdfOptions()->[String:DeckValue] {
        var options:[String:DeckValue] = ["layout":.object(layout == "handouts" ? ["kind":.string(layout),"per_page":.number(Double(perPage))] : ["kind":.string(layout)]),"dpi":.number(dpi),"includeHidden":.bool(hidden),"textLayer":.bool(searchable),"frameSlides":.bool(frame),"paper":.array(paper == "a4" ? [.number(595.28),.number(841.89)] : [.number(612),.number(792)])]
        if let slides=indices() {options["slides"] = .array(slides)}
        return options
    }
    private func options()->[String:DeckValue] {
        if format == "pdf" {return pdfOptions()}
        if image {var options:[String:DeckValue] = ["maxSide":.number(Double(pixels)),"includeHidden":.bool(hidden)];if let slides=indices() {if scope == "current" {options["slide"]=slides.first}else {options["slides"] = .array(slides)}}else {options["all"] = .bool(true)};return options}
        return [:]
    }
}
