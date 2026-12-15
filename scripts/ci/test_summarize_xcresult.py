import importlib.util
import unittest
from pathlib import Path

spec = importlib.util.spec_from_file_location(
    "summarize", Path(__file__).with_name("summarize_xcresult.py")
)
summarize = importlib.util.module_from_spec(spec)
spec.loader.exec_module(summarize)


class SummarizeXcresultTests(unittest.TestCase):
    def test_lists_each_failure_with_its_message(self):
        text = summarize.render({
            "result": "Failed", "passedTests": 10, "failedTests": 1, "skippedTests": 0,
            "testFailures": [{
                "testIdentifierString": "SenkoUITests/SenkoHomeUITests/testCatalog()",
                "failureText": "SenkoHomeUITests.swift:324: XCTAssertTrue failed",
            }],
        })
        self.assertIn("failed: 1", text)
        self.assertIn("SenkoUITests/SenkoHomeUITests/testCatalog()", text)
        self.assertIn("SenkoHomeUITests.swift:324: XCTAssertTrue failed", text)

    def test_adds_file_and_line_from_the_test_tree(self):
        tests = {"testNodes": [{"nodeType": "Unit test bundle", "children": [{
            "nodeType": "Test Case",
            "nodeIdentifier": "SenkoHomeUITests/testCatalog()",
            "children": [{
                "nodeType": "Failure Message",
                "name": "SenkoHomeUITests.swift:330: XCTAssertTrue failed - Fixture catalog loads",
            }],
        }]}]}
        text = summarize.render({"result": "Failed", "testFailures": []}, tests)
        self.assertIn(
            "SenkoHomeUITests/testCatalog(): SenkoHomeUITests.swift:330: "
            "XCTAssertTrue failed - Fixture catalog loads",
            text,
        )
        self.assertNotIn("likely crashed", text)

    def test_flags_a_failed_run_without_assertions_as_a_crash(self):
        text = summarize.render({"result": "Failed", "testFailures": []})
        self.assertIn("likely crashed", text)

    def test_missing_path_or_tool_never_fails_the_build(self):
        self.assertEqual(summarize.main(""), 0)
        self.assertEqual(summarize.main("/nonexistent.xcresult"), 0)


if __name__ == "__main__":
    unittest.main()
