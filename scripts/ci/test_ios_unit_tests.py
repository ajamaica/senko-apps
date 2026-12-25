import tempfile
import unittest
from pathlib import Path

import ios_unit_tests as shards


class PlanTest(unittest.TestCase):
    def test_shards_get_equal_measured_time(self):
        seconds = {"A": 60, "B": 30, "C": 20, "D": 10}
        groups, load = shards.plan(seconds.keys(), seconds, 2)
        self.assertEqual(groups, [["A"], ["B", "C", "D"]])
        self.assertEqual(load, [60, 60])

    def test_an_unmeasured_class_still_gets_a_shard(self):
        groups, _ = shards.plan({"Known", "New"}, {"Known": 5}, 2)
        self.assertEqual(sorted(name for group in groups for name in group), ["Known", "New"])

    def test_the_last_shard_runs_everything_the_others_did_not_take(self):
        groups = [["A", "C"], ["B"], ["D"]]
        self.assertEqual(shards.shard_arguments(groups, 0), ["-only-testing:SenkoTests/A", "-only-testing:SenkoTests/C"])
        self.assertEqual(shards.shard_arguments(groups, 1), ["-only-testing:SenkoTests/B"])
        self.assertEqual(
            shards.shard_arguments(groups, 2),
            ["-only-testing:SenkoTests", "-skip-testing:SenkoTests/A", "-skip-testing:SenkoTests/B",
             "-skip-testing:SenkoTests/C"],
        )

    def test_one_shard_runs_the_whole_target(self):
        self.assertEqual(shards.shard_arguments([["A", "B"]], 0), ["-only-testing:SenkoTests"])

    def test_classes_come_from_the_sources_and_from_measured_subclasses(self):
        with tempfile.TemporaryDirectory() as folder:
            Path(folder, "A.swift").write_text(
                "final class DirectTests: XCTestCase {}\nclass Base: XCTestCase {}\n"
                "final class ViaBaseTests: Base {}\nfinal class Helper {}\n"
            )
            found = shards.test_classes(Path(folder), measured={"ViaBaseTests": 3, "GoneTests": 9})
        self.assertEqual(found, {"DirectTests", "Base", "ViaBaseTests"})


class VerdictTest(unittest.TestCase):
    def log(self, *lines):
        return "\n".join(lines) + "\n"

    def test_a_test_that_passes_on_a_retry_is_reported_but_does_not_fail_the_run(self):
        text = self.log(
            "Test Case '-[SenkoTests.ATests testOne]' failed (0.1 seconds).",
            "Test Case '-[SenkoTests.ATests testTwo]' passed (0.1 seconds).",
            "Test Case '-[SenkoTests.ATests testOne]' passed (0.1 seconds).",
            "Test Suite 'Selected tests' passed at 2026-01-01 00:00:00.000.",
        )
        self.assertEqual(shards.verdict(text), ([], ["ATests/testOne"], True, 2))

    def test_a_test_that_fails_every_time_fails_the_run(self):
        text = self.log(
            "Test Case '-[SenkoTests.ATests testOne]' failed (0.1 seconds).",
            "Test Case '-[SenkoTests.ATests testOne]' failed (0.1 seconds).",
            "Test Suite 'All tests' failed at 2026-01-01 00:00:00.000.",
        )
        self.assertEqual(shards.verdict(text), (["ATests/testOne"], [], True, 1))

    def test_a_run_that_stopped_before_the_end_is_not_finished(self):
        text = self.log("Test Case '-[SenkoTests.ATests testOne]' passed (0.1 seconds).")
        self.assertEqual(shards.verdict(text), ([], [], False, 1))


if __name__ == "__main__":
    unittest.main()
