#!/usr/bin/env python3
"""Turn an Xcode test result into a JUnit XML report.

Usage: xcrun xcresulttool get test-results tests --path BUNDLE | xcresult_junit.py > REPORT.xml

xcodebuild writes no JUnit report, and gate-cache reads only JUnit, so this conversion is what
lets gate-cache record each Apple test's outcome and duration.
"""

from __future__ import annotations

import json
import sys
from dataclasses import dataclass
from typing import Any
from xml.etree import ElementTree as ET

# A node of xcresulttool's JSON, which has no published schema
type ResultNode = dict[str, Any]

# xcresulttool's results, by what JUnit calls them. An expected failure is a pass.
FAILED_RESULTS = {"Failed"}
SKIPPED_RESULTS = {"Skipped"}


class TestResultFormatError(Exception):
    """Raised when the input is not the JSON that `xcresulttool get test-results tests` prints."""


@dataclass(frozen=True)
class TestCase:
    """One test case of the result, as JUnit records it."""

    bundle: str
    identifier: str
    result: str
    seconds: float
    messages: tuple[str, ...]


def test_cases(report: ResultNode) -> list[TestCase]:
    """Collect every test case in a test result, in the order Xcode lists them.

    Args:
        report: The JSON that `xcresulttool get test-results tests` prints.

    Returns:
        list[TestCase]: Each test case, with the test bundle it belongs to.

    Raises:
        TestResultFormatError: If `report` has no `testNodes` list.
    """
    nodes = report.get("testNodes")
    if not isinstance(nodes, list):
        msg = f"expected a testNodes list in the xcresulttool output, got {type(nodes).__name__}"
        raise TestResultFormatError(msg)
    cases: list[TestCase] = []

    def walk(node: ResultNode, bundle: str) -> None:
        if node.get("nodeType") == "Unit test bundle":
            bundle = str(node.get("name", ""))
        children = node.get("children", [])
        if node.get("nodeType") == "Test Case":
            messages = tuple(
                str(child.get("name", ""))
                for child in children
                if child.get("nodeType") == "Failure Message"
            )
            cases.append(
                TestCase(
                    bundle=bundle,
                    identifier=str(node.get("nodeIdentifier", node.get("name", ""))),
                    result=str(node.get("result", "")),
                    seconds=float(node.get("durationInSeconds", 0)),
                    messages=messages,
                )
            )
            return
        for child in children:
            walk(child, bundle)

    for node in nodes:
        walk(node, bundle="")
    return cases


def junit_report(cases: list[TestCase]) -> ET.Element:
    """Build a JUnit report with one test suite per test bundle.

    Args:
        cases: The test cases to record.

    Returns:
        ET.Element: The `testsuites` root element.
    """
    root = ET.Element("testsuites")
    suites: dict[str, ET.Element] = {}
    for case in cases:
        suite = suites.get(case.bundle)
        if suite is None:
            suite = suites[case.bundle] = ET.SubElement(root, "testsuite", name=case.bundle)
        # A test inside nested suites keeps every suite name in its class name
        path, _, name = case.identifier.rpartition("/")
        classname = ".".join(part for part in (case.bundle, path.replace("/", ".")) if part)
        element = ET.SubElement(
            suite, "testcase", classname=classname, name=name, time=f"{case.seconds:.3f}"
        )
        if case.result in FAILED_RESULTS:
            ET.SubElement(element, "failure", message="\n".join(case.messages) or case.result)
        elif case.result in SKIPPED_RESULTS:
            ET.SubElement(element, "skipped")
    for suite in suites.values():
        suite_cases = list(suite)
        suite.set("tests", str(len(suite_cases)))
        suite.set("failures", str(sum(c.find("failure") is not None for c in suite_cases)))
        suite.set("skipped", str(sum(c.find("skipped") is not None for c in suite_cases)))
    return root


def main() -> int:
    """Print the JUnit report for the test result that xcresulttool writes to stdin.

    Returns:
        int: The exit status.
    """
    try:
        cases = test_cases(json.load(sys.stdin))
    except (json.JSONDecodeError, TestResultFormatError) as error:
        print(f"xcresult_junit: {error}", file=sys.stderr)
        return 1
    ET.ElementTree(junit_report(cases)).write(sys.stdout, encoding="unicode", xml_declaration=True)
    return 0


if __name__ == "__main__":
    sys.exit(main())
