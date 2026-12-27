import SwiftUI

// R5: the Fill Series dialog (the menu's Series…, the ribbon's Data › Fill › Series…). It runs
// `edit.fillSeries` (editing-commands.md) on the selection, behind U-3, as one undo step. GridCraft
// fills each column (or row) of the range from its first cell: linear adds the step, growth
// multiplies by it, date steps by the date unit; a stop value ends the series early. From one cell
// the range grows to the stop value, as on Android (fix round 1, I2). The step and the stop are
// bounded, so a series always fits the sheet and no count can overflow (fix round 1, I1).

/// The rules of the Series dialog that don't need the engine.
enum SheetFillSeries {
    /// "Series in": down each column, or across each row.
    enum Direction: String, CaseIterable, Identifiable {
        case columns, rows
        var id: String { rawValue }
        var title: String { self == .columns ? AppLocalized("Columns (Series in)") : AppLocalized("Rows (Series in)") }
    }

    enum Kind: String, CaseIterable, Identifiable {
        case linear, growth, date, autofill
        var id: String { rawValue }
        var title: String {
            switch self {
            case .linear: AppLocalized("Linear")
            case .growth: AppLocalized("Growth")
            case .date: AppLocalized("Date (series type)")
            case .autofill: AppLocalized("AutoFill")
            }
        }
    }

    enum DateUnit: String, CaseIterable, Identifiable {
        case day, weekday, month, year
        var id: String { rawValue }
        var title: String {
            switch self {
            case .day: AppLocalized("Day")
            case .weekday: AppLocalized("Weekday")
            case .month: AppLocalized("Month")
            case .year: AppLocalized("Year")
            }
        }

        /// The largest whole step a date series takes in this unit (fix round 1, I1): far past any
        /// real use, and small enough that no count or month sum can overflow.
        var maxStep: Int {
            switch self {
            case .day, .weekday: 10_000
            case .month: 1_200
            case .year: 100
            }
        }
    }

    /// The workbook's date system: serial 1 is 1 January 1900 (with Excel's phantom 29 February
    /// 1900), or serial 0 is 1 January 1904.
    enum DateSystem: Equatable {
        case d1900, d1904

        /// Days from 1970-01-01 to the serial-0 day this system counts from (for serials it can show).
        var epoch: Int { self == .d1900 ? SheetFillSeries.days(1899, 12, 30) : SheetFillSeries.days(1904, 1, 1) }
        /// The first serial whose date this host computes as GridCraft does.
        var firstSerial: Double { self == .d1900 ? 61 : 0 }
    }

    /// What the dialog sends.
    struct Options: Equatable {
        var direction: Direction
        var kind: Kind = .linear
        var step: Double = 1
        /// The value (or, for dates, the date's serial number) the series stops at; nil runs to the range's end.
        var stop: Double?
        var dateUnit: DateUnit = .day
    }

    /// The largest step or stop the dialog takes: Excel shows 15 significant digits.
    static let maxValue = 1e15
    /// The most cells Series… fills from one cell (Android's cap too).
    static let maxGrownCells = 100_000

    /// GridCraft's own default: across rows when the range is wider than tall, else down columns.
    static func defaultDirection(for range: SheetRange) -> Direction {
        range.cols > range.rows ? .rows : .columns
    }

    /// Whether the selection can take a series: any selection, one cell included (it grows to the stop).
    static func canFill(_ selection: SheetSelection) -> Bool { !selection.wholeRows || !selection.wholeColumns }

    /// `edit.fillSeries`'s params. `dateUnit` goes only with a date series, `stop` only when set.
    static func params(range: String, sheet: Int, _ options: Options) -> [String: Any] {
        var params: [String: Any] = ["range": range, "sheet": sheet, "direction": options.direction.rawValue,
                                     "type": options.kind.rawValue, "step": options.step]
        if let stop = options.stop { params["stop"] = stop }
        if options.kind == .date { params["dateUnit"] = options.dateUnit.rawValue }
        return params
    }

    /// A number typed in the dialog, in the user's locale ("1,5" in German) or plain ("1.5"); nil
    /// when it isn't one. Grouping separators are allowed ("1,000" in English).
    static func number(_ text: String, locale: Locale = .current) -> Double? {
        let trimmed = text.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty else { return nil }
        let formatter = NumberFormatter()
        formatter.locale = locale
        formatter.numberStyle = .decimal
        formatter.isLenient = true
        if let value = formatter.number(from: trimmed)?.doubleValue, value.isFinite { return value }
        if let value = Double(trimmed), value.isFinite { return value }
        return nil
    }

    // MARK: Dates (proleptic Gregorian, as GridCraft counts them)

    /// Days from 1970-01-01 to a civil date (Howard Hinnant's `days_from_civil`).
    static func days(_ year: Int, _ month: Int, _ day: Int) -> Int {
        let y = month <= 2 ? year - 1 : year
        let era = (y >= 0 ? y : y - 399) / 400
        let yoe = y - era * 400
        let mp = (month + 9) % 12
        let doy = (153 * mp + 2) / 5 + day - 1
        let doe = yoe * 365 + yoe / 4 - yoe / 100 + doy
        return era * 146_097 + doe - 719_468
    }

    /// The civil date `days` after 1970-01-01 (`civil_from_days`).
    static func civil(_ days: Int) -> (year: Int, month: Int, day: Int) {
        let z = days + 719_468
        let era = (z >= 0 ? z : z - 146_096) / 146_097
        let doe = z - era * 146_097
        let yoe = (doe - doe / 1_460 + doe / 36_524 - doe / 146_096) / 365
        let doy = doe - (365 * yoe + yoe / 4 - yoe / 100)
        let mp = (5 * doy + 2) / 153
        let day = doy - (153 * mp + 2) / 5 + 1
        let month = mp < 10 ? mp + 3 : mp - 9
        return (yoe + era * 400 + (month <= 2 ? 1 : 0), month, day)
    }

    static func daysInMonth(_ year: Int, _ month: Int) -> Int {
        switch month {
        case 2: (year % 4 == 0 && year % 100 != 0) || year % 400 == 0 ? 29 : 28
        case 4, 6, 9, 11: 30
        default: 31
        }
    }

    /// Serials a date series handles: GridCraft has no date outside them (9999-12-31 is 2,958,465).
    static func isDateSerial(_ serial: Double) -> Bool { serial.isFinite && abs(serial) < 3_000_000 }

    /// The day of the week of a serial (0 is Sunday); -1 for a number that is no date (fix round 2, N2:
    /// a start such as 9.3e18 never reaches an `Int` conversion).
    static func weekdayOf(_ serial: Double, _ system: DateSystem = .d1900) -> Int {
        guard isDateSerial(serial) else { return -1 }
        let day = system.epoch + Int(serial.rounded(.down))
        return ((day + 4) % 7 + 7) % 7
    }

    /// `serial` moved by `months`, its day clamped to the new month's length (31 Jan + 1 month is 28 Feb);
    /// the time of day is kept. Nil outside 1 March 1900 (1 January 1904) to 9999, as GridCraft has no
    /// date there.
    static func addMonths(_ serial: Double, _ months: Int, _ system: DateSystem = .d1900) -> Double? {
        guard isDateSerial(serial), serial >= system.firstSerial else { return nil }
        let whole = serial.rounded(.down)
        let date = civil(system.epoch + Int(whole))
        let (index, overflow) = (date.year * 12 + date.month - 1).addingReportingOverflow(months)
        guard !overflow else { return nil }
        let year = index >= 0 ? index / 12 : (index - 11) / 12
        let month = index - year * 12 + 1
        guard (1...9_999).contains(year) else { return nil }
        let moved = days(year, month, min(date.day, daysInMonth(year, month))) - system.epoch
        return Double(moved) + (serial - whole)
    }

    /// `serial` moved by `count` weekdays (negative: back), stepping a day at a time over weekends as
    /// GridCraft does, in constant time: from a weekday, five weekdays on is seven days on.
    static func addWeekdays(_ serial: Double, _ count: Int, _ system: DateSystem = .d1900) -> Double {
        // No date there: the value stays (the series stops at the stop, or fills the range unchanged).
        guard isDateSerial(serial) else { return serial }
        var day = serial
        var left = Int(clamping: count.magnitude)
        let direction: Double = count < 0 ? -1 : 1
        func weekday() -> Bool { let w = weekdayOf(day, system); return w != 0 && w != 6 }
        while left > 0 && (left % 5 != 0 || !weekday()) {
            day += direction
            if weekday() { left -= 1 }
        }
        return day + direction * Double(left / 5) * 7
    }

    /// The series' value at `index`, from the one before it (`previous`) and the first (`start`). The
    /// step is bounded first (`problem`), so the whole-number conversions here never trap.
    static func next(after previous: Double, start: Double, index: Int, _ options: Options, system: DateSystem = .d1900) -> Double {
        let step = options.step
        switch options.kind {
        case .growth: return previous * step
        case .date:
            guard let whole = Int(exactly: step.rounded(.towardZero)) else { return previous + step }
            switch options.dateUnit {
            case .month, .year:
                let perStep = options.dateUnit == .year ? 12 : 1
                let (scaled, overflowA) = whole.multipliedReportingOverflow(by: perStep)
                let (months, overflowB) = scaled.multipliedReportingOverflow(by: index)
                guard !overflowA, !overflowB else { return previous }
                return addMonths(start, months, system) ?? previous
            case .weekday:
                return addWeekdays(previous, whole, system)
            case .day: return previous + step
            }
        case .linear, .autofill: return previous + step
        }
    }

    /// How many cells of one column (or row) of `length` cells the series fills from `start`, its first
    /// cell included, counted as GridCraft's `fill::series` steps. It stops before the first value
    /// past `stop`.
    static func filledLength(start: Double, length: Int, _ options: Options, system: DateSystem = .d1900) -> Int {
        guard length > 1, let stop = options.stop else { return max(length, 1) }
        var value = start
        for index in 1..<length {
            value = next(after: value, start: start, index: index, options, system: system)
            if options.step >= 0 ? value > stop : value < stop { return index }
        }
        return length
    }

    /// The range the series filled: the first `count` cells of each lane (all lanes share the longest).
    static func filledRange(_ range: SheetRange, direction: Direction, count: Int) -> SheetRange {
        direction == .rows ? SheetRange(row: range.row, col: range.col, rows: range.rows, cols: max(1, min(count, range.cols)))
            : SheetRange(row: range.row, col: range.col, rows: max(1, min(count, range.rows)), cols: range.cols)
    }

    /// The serial number the workbook's date system gives `date`'s day, in the user's calendar day.
    static func serial(of date: Date, calendar: Calendar = .current, system: DateSystem = .d1900) -> Double {
        let parts = calendar.dateComponents([.year, .month, .day], from: date)
        return Double(days(parts.year ?? 1970, parts.month ?? 1, parts.day ?? 1) - system.epoch)
    }

    /// Why the step or stop can't be sent, or nil (fix round 1, I1): a number, finite, at most 1e15;
    /// a date step a whole number within its unit's bound.
    static func problem(step: String, stop: String, kind: Kind, unit: DateUnit = .day, stopIsDate: Bool, locale: Locale = .current) -> String? {
        guard let value = number(step, locale: locale) else { return AppLocalized("Enter a number for the step value.") }
        guard abs(value) <= maxValue else { return AppLocalized("Use a step value between -1E+15 and 1E+15.") }
        if kind == .date {
            guard value == value.rounded() else { return AppLocalized("A date series steps by whole days, months or years.") }
            guard abs(value) <= Double(unit.maxStep) else {
                return String(format: AppLocalized("Use a step of at most %lld for this date unit."), unit.maxStep)
            }
        }
        let usesTypedStop = !(kind == .date && stopIsDate)
        if usesTypedStop, !stop.trimmingCharacters(in: .whitespaces).isEmpty {
            guard let stopValue = number(stop, locale: locale) else { return AppLocalized("Enter a number for the stop value, or leave it empty.") }
            guard abs(stopValue) <= maxValue else { return AppLocalized("Use a stop value between -1E+15 and 1E+15.") }
        }
        return nil
    }

    /// From one cell (fix round 1, I2): the range the series grows to, down (columns) or across (rows),
    /// counting from `start` to the stop as GridCraft will fill it, up to `maxGrownCells` and the
    /// sheet's edge. Nil, with the reason, when it can't.
    static func grow(from cell: SheetCell, start: Double?, _ options: Options, system: DateSystem) -> Result<SheetRange, GrowProblem> {
        guard let start else { return .failure(.noStart) }
        guard options.stop != nil else { return .failure(.noStop) }
        let edge = options.direction == .rows ? SheetLimits.cols - cell.col : SheetLimits.rows - cell.row
        let cap = min(maxGrownCells, edge)
        let count = filledLength(start: start, length: cap + 1, options, system: system)
        guard count <= cap else { return .failure(.tooMany(cap)) }
        guard count > 1 else { return .failure(.nothing) }
        return .success(options.direction == .rows ? SheetRange(row: cell.row, col: cell.col, rows: 1, cols: count)
                        : SheetRange(row: cell.row, col: cell.col, rows: count, cols: 1))
    }

    enum GrowProblem: Error, Equatable {
        case noStart, noStop, tooMany(Int), nothing

        var message: String {
            switch self {
            case .noStart: AppLocalized("Type a number or date in the cell to start the series from.")
            case .noStop: AppLocalized("Enter a stop value: from one cell the series fills up to it.")
            case .tooMany(let cap): AppLocalized("The series would fill more than \(cap) cells. Use a nearer stop value or a larger step.")
            case .nothing: AppLocalized("The stop value comes before the next value, so there is nothing to fill.")
            }
        }
    }
}

/// The dialog's target: the range and sheet the user saw when they asked. From one cell, `start` is
/// its number (nil when it holds none) and the range grows at Fill.
struct SheetsSeriesRequest: Identifiable, Equatable {
    let id = UUID()
    let range: String
    let sheet: Int
    let direction: SheetFillSeries.Direction
    var single: SheetCell?
    var start: Double?
    var system: SheetFillSeries.DateSystem = .d1900

    init(range: String, sheet: Int, direction: SheetFillSeries.Direction, single: SheetCell? = nil, start: Double? = nil,
         system: SheetFillSeries.DateSystem = .d1900) {
        (self.range, self.sheet, self.direction, self.single, self.start, self.system) = (range, sheet, direction, single, start, system)
    }

    /// The same request on another range (one cell grown to the stop).
    func on(_ range: SheetRange) -> SheetsSeriesRequest {
        SheetsSeriesRequest(range: SheetSelection.a1(range), sheet: sheet, direction: direction, system: system)
    }
}

extension SheetsDocumentModel {
    /// Whether Series… is offered and enabled for this selection.
    var canFillSeries: Bool {
        acceptsInput && commands.isEnabled("edit.fillSeries") && SheetFillSeries.canFill(currentSelection)
    }

    /// Series…: U-3 first (nothing is typed into a dialog the file can't take), then, in the lane, the
    /// workbook's date system and (from one cell) the cell's number are read, and the dialog opens on
    /// the selection as it was. Whole rows and columns are cut to the used range.
    func requestFillSeries() {
        guard canFillSeries else { return }
        if editing { commitEditing(move: nil) }
        endFill()
        let selection = currentSelection, sheet = self.sheet
        let range = commandRange(selection)
        let direction = SheetFillSeries.defaultDirection(for: selection.range)
        requestChange { [weak self] in
            self?.lane.submit { [weak self] in
                guard let self, self.acceptsInput else { return }
                let system = await self.workbookDateSystem()
                var start: Double?
                if selection.isSingleCell {
                    let get = Self.command("cell.get", ["sheet": sheet, "cell": selection.active.a1])
                    if let output = try? await self.engine.run(get, revision: self.revision),
                       case .number(let value)? = SheetCellValue(Self.result(of: output)?["value"]) { start = value }
                }
                self.seriesRequest = SheetsSeriesRequest(range: range, sheet: sheet, direction: direction,
                                                         single: selection.isSingleCell ? selection.active : nil, start: start, system: system)
            }
        }
    }

    /// Lane step: the workbook's date system (fix round 1, M4), read once per open by evaluating
    /// `DATE(1904,1,1)` without changing the sheet (`formulas.evaluate`): 0 in the 1904 system.
    func workbookDateSystem() async -> SheetFillSeries.DateSystem {
        if let known = dateSystem { return known }
        let probe = Self.command("formulas.evaluate", ["formula": "=DATE(1904,1,1)"])
        var system = SheetFillSeries.DateSystem.d1900
        if let output = try? await engine.run(probe, revision: revision) {
            revision = output.revision
            let answer = (try? JSONSerialization.jsonObject(with: output.bytes)) as? [String: Any]
            if case .number(let value)? = SheetCellValue(answer?["result"]), value == 0 { system = .d1904 }
        }
        dateSystem = system
        return system
    }

    /// The dialog's Fill: one `edit.fillSeries` through the lane, as one undo step. Then the selection
    /// is exactly the filled range: each lane's first value is read (`cell.get`) and its series counted
    /// as GridCraft counts it, in the workbook's date system, so a stop value that ends the series early
    /// leaves the rest unselected.
    @discardableResult
    func fillSeries(_ request: SheetsSeriesRequest, _ options: SheetFillSeries.Options) -> Task<Outcome, Never>? {
        guard acceptsInput else { return nil }
        var task: Task<Outcome, Never>?
        requestChange { [weak self] in
            task = self?.enqueueEdit([Self.step("edit.fillSeries", SheetFillSeries.params(range: request.range, sheet: request.sheet, options))],
                                     then: { [weak self] outcome in
                guard case .done = outcome, let self, let range = SheetRange(a1: request.range) else { return }
                self.lane.submit { [weak self] in await self?.selectFilled(range, request: request, options) }
            })
        }
        return task
    }

    /// Lane step after a series: selects the cells it filled, on the sheet it filled.
    private func selectFilled(_ range: SheetRange, request: SheetsSeriesRequest, _ options: SheetFillSeries.Options) async {
        guard acceptsInput, sheet == request.sheet else { return }
        let system = await workbookDateSystem()
        let lanes = options.direction == .rows ? range.rows : range.cols
        let length = options.direction == .rows ? range.cols : range.rows
        var longest = 0
        // A lane past the first 512 is taken as filled whole (GridCraft's count is per lane).
        for lane in 0..<min(lanes, 512) {
            let first = options.direction == .rows ? SheetCell(row: range.row + lane, col: range.col) : SheetCell(row: range.row, col: range.col + lane)
            let request = Self.command("cell.get", ["sheet": sheet, "cell": first.a1])
            guard let output = try? await engine.run(request, revision: revision),
                  case .number(let start)? = SheetCellValue(Self.result(of: output)?["value"]) else { continue }
            longest = max(longest, SheetFillSeries.filledLength(start: start, length: length, options, system: system))
        }
        if lanes > 512 { longest = length }
        guard longest > 0 else { return }
        select(range: SheetFillSeries.filledRange(range, direction: options.direction, count: longest), active: SheetCell(row: range.row, col: range.col))
    }
}

/// Series…: Excel's dialog as a form. "Series in" (Columns or Rows), Type (Linear, Growth, Date,
/// AutoFill), the date unit for dates, the step and an optional stop (a date for a date series). From
/// one cell the stop is required, and the range grows to it.
struct SheetsSeriesSheet: View {
    let request: SheetsSeriesRequest
    /// Fill: the request (its range grown from one cell) and the options.
    let onFill: (SheetsSeriesRequest, SheetFillSeries.Options) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var direction: SheetFillSeries.Direction
    @State private var kind = SheetFillSeries.Kind.linear
    @State private var unit = SheetFillSeries.DateUnit.day
    @State private var step = "1"
    @State private var stop = ""
    @State private var stopsAtDate = false
    @State private var stopDate = Date()
    @State private var problem: String?
    /// The keyboard goes when Fill is refused, so the message under the fields shows.
    @FocusState private var typing: Bool

    init(request: SheetsSeriesRequest, onFill: @escaping (SheetsSeriesRequest, SheetFillSeries.Options) -> Void) {
        self.request = request
        self.onFill = onFill
        _direction = State(initialValue: request.direction)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Picker(AppLocalized("Series in"), selection: $direction) {
                        ForEach(SheetFillSeries.Direction.allCases) { Text($0.title).tag($0) }
                    }
                    .pickerStyle(.segmented)
                    .accessibilityIdentifier("sheets.series.direction")
                } header: {
                    Text(AppLocalized("Series in"))
                } footer: {
                    if let cell = request.single {
                        Text(String(format: AppLocalized("Fills from %@ up to the stop value."), cell.a1))
                    } else {
                        Text(String(format: AppLocalized("Fills %@ from its first values."), request.range))
                    }
                }
                Section(AppLocalized("Type (series type)")) {
                    Picker(AppLocalized("Type (series type)"), selection: $kind) {
                        ForEach(SheetFillSeries.Kind.allCases) { Text($0.title).tag($0) }
                    }
                    .pickerStyle(.inline)
                    .labelsHidden()
                    .accessibilityIdentifier("sheets.series.type")
                    if kind == .date {
                        Picker(AppLocalized("Date unit"), selection: $unit) {
                            ForEach(SheetFillSeries.DateUnit.allCases) { Text($0.title).tag($0) }
                        }
                        .accessibilityIdentifier("sheets.series.unit")
                    }
                }
                Section {
                    LabeledContent(AppLocalized("Step value")) {
                        TextField(AppLocalized("Step value"), text: $step)
                            .keyboardType(.numbersAndPunctuation).keepsLeftToRight()
                            .multilineTextAlignment(.trailing)
                            .focused($typing)
                            .accessibilityIdentifier("sheets.series.step")
                    }
                    if kind == .date {
                        Toggle(AppLocalized("Stop at a date"), isOn: $stopsAtDate)
                            .accessibilityIdentifier("sheets.series.stopsAtDate")
                    }
                    if kind == .date && stopsAtDate {
                        DatePicker(AppLocalized("Stop value"), selection: $stopDate, displayedComponents: .date)
                            .accessibilityIdentifier("sheets.series.stopDate")
                    } else {
                        LabeledContent(AppLocalized("Stop value")) {
                            TextField(request.single == nil ? AppLocalized("Optional (stop value)") : AppLocalized("Required"), text: $stop)
                                .keyboardType(.numbersAndPunctuation).keepsLeftToRight()
                                .multilineTextAlignment(.trailing)
                                .focused($typing)
                                .accessibilityIdentifier("sheets.series.stop")
                        }
                    }
                } footer: {
                    if let problem {
                        Text(problem)
                            .foregroundStyle(SenkoColor.ember)
                            .accessibilityIdentifier("sheets.series.problem")
                    }
                }
            }
            .scrollContentBackground(.hidden)
            .background(SenkoColor.paper.ignoresSafeArea())
            .senkoNavigationTitle(Text(AppLocalized("Series (Series dialog)")))
            .toolbar {
                // style: exception (System alerts, menus and lists: Cancel in the Series dialog's own navigation bar, not the editor's)
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }.accessibilityIdentifier("sheets.series.cancel")
                }
                // style: exception (System alerts, menus and lists: Fill in the Series dialog's own navigation bar, not the editor's)
                ToolbarItem(placement: .confirmationAction) {
                    Button(AppLocalized("Fill (Series button)"), action: fill).accessibilityIdentifier("sheets.series.fill")
                }
            }
            .onChange(of: step) { _, _ in problem = nil }
            .onChange(of: stop) { _, _ in problem = nil }
            .onChange(of: kind) { _, _ in problem = nil }
            .onChange(of: unit) { _, _ in problem = nil }
        }
        .presentationDetents([.large])
        .tint(SenkoColor.ember)
        .accessibilityIdentifier("sheets.series")
    }

    private func fill() {
        switch SheetsSeriesSheet.plan(request, direction: direction, kind: kind, unit: unit, step: step, stop: stop,
                                      stopDate: kind == .date && stopsAtDate ? stopDate : nil) {
        case .failure(let message):
            typing = false
            problem = message.text
        case .success(let (target, options)):
            onFill(target, options)
            dismiss()
        }
    }

    struct Problem: Error { let text: String }

    /// What Fill sends, or the inline message (fix round 1, I1 and I2): the step and stop checked, and
    /// from one cell the range grown to the stop.
    static func plan(_ request: SheetsSeriesRequest, direction: SheetFillSeries.Direction, kind: SheetFillSeries.Kind,
                     unit: SheetFillSeries.DateUnit, step: String, stop: String, stopDate: Date?,
                     locale: Locale = .current) -> Result<(SheetsSeriesRequest, SheetFillSeries.Options), Problem> {
        if let problem = SheetFillSeries.problem(step: step, stop: stop, kind: kind, unit: unit, stopIsDate: stopDate != nil, locale: locale) {
            return .failure(Problem(text: problem))
        }
        var options = SheetFillSeries.Options(direction: direction, kind: kind, dateUnit: unit)
        options.step = SheetFillSeries.number(step, locale: locale) ?? 1
        if let stopDate {
            options.stop = SheetFillSeries.serial(of: stopDate, system: request.system)
        } else {
            options.stop = SheetFillSeries.number(stop, locale: locale)
        }
        guard let cell = request.single else { return .success((request, options)) }
        switch SheetFillSeries.grow(from: cell, start: request.start, options, system: request.system) {
        case .success(let range): return .success((request.on(range), options))
        case .failure(let problem): return .failure(Problem(text: problem.message))
        }
    }
}
