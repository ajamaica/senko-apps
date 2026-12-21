#if !targetEnvironment(macCatalyst)
import CoreBluetooth
import HealthKit
import XCTest
@testable import Senko

/// Pure pieces of the native-tool bug fixes: HealthKit category values,
/// Bluetooth UUID validation, FeliCa block lists and argument parsing.
final class NativeToolFixesTests: XCTestCase {

    // MARK: - apple-healthkit log: category values

    private func stored(_ type: String, _ value: String, file: StaticString = #filePath, line: UInt = #line) -> Int? {
        guard let kind = HealthTool.categoryKind(type) else {
            XCTFail("unknown category type \(type)", file: file, line: line)
            return nil
        }
        if case .success(let raw) = HealthTool.categoryValue(kind, value) { return raw }
        return nil
    }

    private func assertStores(_ type: String, _ expected: [String: Int], file: StaticString = #filePath, line: UInt = #line) {
        for (name, raw) in expected {
            XCTAssertEqual(stored(type, name, file: file, line: line), raw, "\(type) --value \(name)", file: file, line: line)
        }
    }

    func testSymptomSeverityStoresTheSeverityRawValues() {
        assertStores("headache", [
            "not-present": HKCategoryValueSeverity.notPresent.rawValue,
            "mild": HKCategoryValueSeverity.mild.rawValue,
            "moderate": HKCategoryValueSeverity.moderate.rawValue,
            "severe": HKCategoryValueSeverity.severe.rawValue,
        ])
        XCTAssertEqual(stored("headache", "not-present"), 1)
        XCTAssertEqual(stored("headache", "severe"), 4)
        // The documented 0-3 index form picks the same names.
        XCTAssertEqual(stored("headache", "0"), HKCategoryValueSeverity.notPresent.rawValue)
        XCTAssertEqual(stored("headache", "3"), HKCategoryValueSeverity.severe.rawValue)
        XCTAssertNil(stored("headache", "4"))
        XCTAssertEqual(stored("nausea", "MILD"), HKCategoryValueSeverity.mild.rawValue)
    }

    func testPresenceSymptomsStorePresenceValues() {
        for type in ["mood-changes", "sleep-changes"] {
            assertStores(type, [
                "present": HKCategoryValuePresence.present.rawValue,
                "not-present": HKCategoryValuePresence.notPresent.rawValue,
                "mild": HKCategoryValuePresence.present.rawValue,
                "severe": HKCategoryValuePresence.present.rawValue,
            ])
        }
    }

    func testAppetiteChangesStoreAppetiteValues() {
        assertStores("appetite-changes", [
            "unspecified": HKCategoryValueAppetiteChanges.unspecified.rawValue,
            "no-change": HKCategoryValueAppetiteChanges.noChange.rawValue,
            "decreased": HKCategoryValueAppetiteChanges.decreased.rawValue,
            "increased": HKCategoryValueAppetiteChanges.increased.rawValue,
            "not-present": HKCategoryValueAppetiteChanges.noChange.rawValue,
        ])
    }

    func testOccurrenceOnlyTypesStoreNotApplicableAndRejectAbsence() {
        for type in ["sexual-activity", "intermenstrual-bleeding", "pregnancy", "lactation",
                     "prolonged-menstrual-periods", "irregular-menstrual-cycles"] {
            XCTAssertEqual(stored(type, "present"), HKCategoryValue.notApplicable.rawValue, type)
            XCTAssertEqual(stored(type, "1"), HKCategoryValue.notApplicable.rawValue, type)
            guard let kind = HealthTool.categoryKind(type),
                  case .failure(let error) = HealthTool.categoryValue(kind, "not-present") else {
                return XCTFail("\(type) not-present should be rejected")
            }
            XCTAssertTrue(error.message.contains("not-present"), error.message)
        }
    }

    func testStandHourStoresStoodZeroIdleOne() {
        assertStores("apple-stand-hour", [
            "stood": HKCategoryValueAppleStandHour.stood.rawValue,
            "idle": HKCategoryValueAppleStandHour.idle.rawValue,
        ])
        XCTAssertEqual(stored("apple-stand-hour", "stood"), 0)
        XCTAssertEqual(stored("apple-stand-hour", "idle"), 1)
    }

    func testSleepStoresSleepAnalysisValuesAndAcceptsReadNames() {
        assertStores("sleep", [
            "inBed": HKCategoryValueSleepAnalysis.inBed.rawValue,
            "asleep": HKCategoryValueSleepAnalysis.asleepUnspecified.rawValue,
            "awake": HKCategoryValueSleepAnalysis.awake.rawValue,
            "core": HKCategoryValueSleepAnalysis.asleepCore.rawValue,
            "deep": HKCategoryValueSleepAnalysis.asleepDeep.rawValue,
            "rem": HKCategoryValueSleepAnalysis.asleepREM.rawValue,
            // What `apple-healthkit sleep` prints.
            "asleepCore": HKCategoryValueSleepAnalysis.asleepCore.rawValue,
            "asleepDeep": HKCategoryValueSleepAnalysis.asleepDeep.rawValue,
            "asleepREM": HKCategoryValueSleepAnalysis.asleepREM.rawValue,
            "asleepUnspecified": HKCategoryValueSleepAnalysis.asleepUnspecified.rawValue,
        ])
        XCTAssertEqual(HealthTool.categoryKind("sleep")?.values, ["inBed", "asleep", "awake", "rem", "core", "deep"])
    }

    func testReproductiveEnumsStoreTheirRawValues() {
        assertStores("menstrual-flow", [
            "unspecified": HKCategoryValueVaginalBleeding.unspecified.rawValue,
            "light": HKCategoryValueVaginalBleeding.light.rawValue,
            "medium": HKCategoryValueVaginalBleeding.medium.rawValue,
            "heavy": HKCategoryValueVaginalBleeding.heavy.rawValue,
        ])
        assertStores("ovulation-test", [
            "negative": HKCategoryValueOvulationTestResult.negative.rawValue,
            "luteinizing-hormone-surge": HKCategoryValueOvulationTestResult.luteinizingHormoneSurge.rawValue,
            "indeterminate": HKCategoryValueOvulationTestResult.indeterminate.rawValue,
            "estrogen-surge": HKCategoryValueOvulationTestResult.estrogenSurge.rawValue,
        ])
        assertStores("cervical-mucus", [
            "dry": HKCategoryValueCervicalMucusQuality.dry.rawValue,
            "sticky": HKCategoryValueCervicalMucusQuality.sticky.rawValue,
            "creamy": HKCategoryValueCervicalMucusQuality.creamy.rawValue,
            "watery": HKCategoryValueCervicalMucusQuality.watery.rawValue,
            "egg-white": HKCategoryValueCervicalMucusQuality.eggWhite.rawValue,
        ])
        assertStores("contraceptive", [
            "unspecified": HKCategoryValueContraceptive.unspecified.rawValue,
            "implant": HKCategoryValueContraceptive.implant.rawValue,
            "injection": HKCategoryValueContraceptive.injection.rawValue,
            "iud": HKCategoryValueContraceptive.intrauterineDevice.rawValue,
            "intravaginal-ring": HKCategoryValueContraceptive.intravaginalRing.rawValue,
            "oral": HKCategoryValueContraceptive.oral.rawValue,
            "patch": HKCategoryValueContraceptive.patch.rawValue,
        ])
        assertStores("pregnancy-test", [
            "negative": HKCategoryValuePregnancyTestResult.negative.rawValue,
            "positive": HKCategoryValuePregnancyTestResult.positive.rawValue,
            "indeterminate": HKCategoryValuePregnancyTestResult.indeterminate.rawValue,
        ])
        assertStores("progesterone-test", [
            "negative": HKCategoryValueProgesteroneTestResult.negative.rawValue,
            "positive": HKCategoryValueProgesteroneTestResult.positive.rawValue,
            "indeterminate": HKCategoryValueProgesteroneTestResult.indeterminate.rawValue,
        ])
        for type in ["bleeding-during-pregnancy", "bleeding-after-pregnancy"] {
            assertStores(type, [
                "light": HKCategoryValueVaginalBleeding.light.rawValue,
                "none": HKCategoryValueVaginalBleeding.none.rawValue,
                "present": HKCategoryValueVaginalBleeding.unspecified.rawValue,
                "not-present": HKCategoryValueVaginalBleeding.none.rawValue,
            ])
        }
    }

    func testWalkingSteadinessStoresEventValues() {
        assertStores("walking-steadiness-event", [
            "initial-low": HKCategoryValueAppleWalkingSteadinessEvent.initialLow.rawValue,
            "initial-very-low": HKCategoryValueAppleWalkingSteadinessEvent.initialVeryLow.rawValue,
            "repeat-low": HKCategoryValueAppleWalkingSteadinessEvent.repeatLow.rawValue,
            "repeat-very-low": HKCategoryValueAppleWalkingSteadinessEvent.repeatVeryLow.rawValue,
        ])
    }

    func testUnknownNamesListTheValidValues() {
        guard let kind = HealthTool.categoryKind("apple-stand-hour"),
              case .failure(let error) = HealthTool.categoryValue(kind, "sitting") else {
            return XCTFail("expected a failure")
        }
        XCTAssertEqual(error.message, "Invalid --value 'sitting'. Valid values: idle, stood")
    }

    func testTypesWithoutNamesTakeTheRawInteger() {
        XCTAssertEqual(stored("mindful-session", "0"), 0)
        XCTAssertEqual(stored("low-cardio-fitness-event", "1"), 1)
    }

    /// Every named value HealthKit accepts for its type, so a save can't raise.
    func testEveryListedNameBuildsAValidSample() {
        for name in HealthTool.categoryNames {
            guard let kind = HealthTool.categoryKind(name), let options = kind.options else { continue }
            let type = HKCategoryType(kind.id)
            for option in options {
                guard case .value(let raw) = option.stored else { continue }
                let exception = HealthTool.catchObjCException {
                    _ = HKCategorySample(type: type, value: raw, start: Date(), end: Date(),
                                         metadata: HealthTool.requiredCategoryMetadata(kind, cycleStart: false))
                }
                XCTAssertNil(exception.map { "\(name) \(option.name) → \(raw): \($0.name) \($0.reason ?? "")" })
            }
        }
    }

    // MARK: - apple-bluetooth: UUID validation

    func testBluetoothUUIDValidation() {
        for valid in ["180D", "2a37", "0000180D", "0000180D-0000-1000-8000-00805F9B34FB"] {
            XCTAssertTrue(BluetoothTool.isValidBluetoothUUID(valid), valid)
        }
        for invalid in ["", "18", "180", "180G", "12345", "0000180D0", "heart-rate", "0000180D-0000-1000-8000"] {
            XCTAssertFalse(BluetoothTool.isValidBluetoothUUID(invalid), invalid)
        }
    }

    func testEveryValidBluetoothUUIDIsAcceptedByCoreBluetooth() {
        for valid in ["180D", "0000180D", "0000180D-0000-1000-8000-00805F9B34FB"] {
            XCTAssertNil(HealthTool.catchObjCException { _ = CBUUID(string: valid) }.map(\.name), valid)
        }
    }

    // MARK: - apple-nfc felica --bc

    func testFeliCaBlockListExpandsTwoByteElements() {
        let list = NFCTool.feliCaBlockList(Data([0x80, 0x00]), count: 3)
        XCTAssertEqual(list, [Data([0x80, 0x00]), Data([0x80, 0x01]), Data([0x80, 0x02])])
        XCTAssertNil(NFCTool.feliCaBlockList(Data([0x80, 0xFE]), count: 3))
    }

    func testFeliCaBlockListExpandsThreeByteElements() {
        let list = NFCTool.feliCaBlockList(Data([0x00, 0xFF, 0x00]), count: 2)
        XCTAssertEqual(list, [Data([0x00, 0xFF, 0x00]), Data([0x00, 0x00, 0x01])])
    }

    func testFeliCaBlockListRejectsMalformedElements() {
        XCTAssertNil(NFCTool.feliCaBlockList(Data(), count: 2))
        XCTAssertNil(NFCTool.feliCaBlockList(Data([0x80, 0x00, 0x80, 0x01]), count: 2))
        XCTAssertNil(NFCTool.feliCaBlockList(Data([0x00, 0x00]), count: 2))
    }

    // MARK: - Positionals (apple-nfc lookups, senko-debug)

    private func call(_ tool: String, _ args: String...) -> NativeToolCall {
        NativeToolCall(tool: tool, argv: [tool] + args)
    }

    func testFirstPositionalIsTheArgumentAfterTheSubcommand() {
        XCTAssertEqual(call("apple-nfc", "lookup-tag", "9F36").positionals.first, "9F36")
        XCTAssertEqual(DebugTool.firstPositional(call("senko-debug", "search", "Chat", "--scope", "type")), "Chat")
        XCTAssertEqual(DebugTool.firstPositional(call("senko-debug", "inspect", "0x10abc1234")), "0x10abc1234")
        XCTAssertNil(DebugTool.firstPositional(call("senko-debug", "ls")))
    }

    func testExecPassesEverythingAfterTheSubcommandThrough() {
        XCTAssertEqual(call("senko-debug", "exec", "ls", "-la", "/var/senko").argumentsAfterSubcommand,
                       ["ls", "-la", "/var/senko"])
        XCTAssertEqual(call("senko-debug", "exec", "grep", "--color", "x", "f").argumentsAfterSubcommand,
                       ["grep", "--color", "x", "f"])
        XCTAssertEqual(call("senko-debug", "exec").argumentsAfterSubcommand, [])
        XCTAssertEqual(call("senko-debug", "-q", "exec", "pwd").argumentsAfterSubcommand, ["pwd"])
    }

    func testDebugRPCCommandsMatchExactly() {
        XCTAssertTrue(DebugTool.rpcCommands.contains("search"))
        XCTAssertFalse(DebugTool.rpcCommands.contains("s"))
        XCTAssertFalse(DebugTool.rpcCommands.contains("view"))
        XCTAssertFalse(DebugTool.rpcCommands.contains("logs"))
    }
}
#endif
