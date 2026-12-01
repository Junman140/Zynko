#!/usr/bin/env python3
from __future__ import annotations

import unittest
import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
from check_native_error_handling import violations_in_source


class NativeErrorHandlingTest(unittest.TestCase):
    def test_empty_kotlin_catch_is_rejected(self) -> None:
        self.assertIn(
            "fixture.kt:1: empty catch block",
            violations_in_source("try { work() } catch (error: Exception) {}", "fixture.kt"),
        )

    def test_comment_only_catch_is_rejected(self) -> None:
        issues = violations_in_source("try {} catch { /* ignored */ }", "fixture.swift")
        self.assertEqual(["fixture.swift:1: empty catch block"], issues)

    def test_string_braces_do_not_hide_empty_catch(self) -> None:
        issues = violations_in_source('try {} catch { let note = "}" }', "fixture.swift")
        self.assertEqual([], issues)
        self.assertEqual(
            ["fixture.swift:1: empty catch block"],
            violations_in_source('try {} catch { "}" }', "fixture.swift"),
        )

    def test_kotlin_discarded_exception_is_rejected(self) -> None:
        issues = violations_in_source("try { work() } catch (_: Exception) { fallback() }", "fixture.kt")
        self.assertEqual(["fixture.kt:1: Kotlin catch discards the exception"], issues)

    def test_nested_braces_in_nonempty_catch_are_allowed(self) -> None:
        source = "try {} catch (error: Exception) { if (true) { recover(error) } }"
        self.assertEqual([], violations_in_source(source, "fixture.kt"))


if __name__ == "__main__":
    unittest.main()
