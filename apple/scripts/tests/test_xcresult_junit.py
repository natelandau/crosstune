"""Tests for the JUnit report made from an Xcode test result."""

import pytest

import xcresult_junit


def case(identifier, result="Passed", seconds=0.5, children=()):
    return {
        "nodeType": "Test Case",
        "name": identifier.rsplit("/", 1)[-1],
        "nodeIdentifier": identifier,
        "result": result,
        "durationInSeconds": seconds,
        "children": list(children),
    }


def report(*cases, bundle="CrosstuneSyncTests"):
    return {
        "testNodes": [
            {
                "nodeType": "Test Plan",
                "name": "CrosstuneKit-Package",
                "children": [
                    {"nodeType": "Unit test bundle", "name": bundle, "children": list(cases)}
                ],
            }
        ]
    }


def junit_cases(json_report):
    root = xcresult_junit.junit_report(xcresult_junit.test_cases(json_report))
    return root.findall("testsuite/testcase")


def test_each_test_case_is_named_by_its_bundle_and_suites():
    parameterized = case(
        "PushTests/sendsEachRow(_:)",
        seconds=2.25,
        children=[{"nodeType": "Arguments", "name": "one row", "durationInSeconds": 1.0}],
    )
    nested = case("PushTests/Retry/retriesAfterAFailure()")

    elements = junit_cases(report(parameterized, nested))

    assert [(e.get("classname"), e.get("name"), e.get("time")) for e in elements] == [
        ("CrosstuneSyncTests.PushTests", "sendsEachRow(_:)", "2.250"),
        ("CrosstuneSyncTests.PushTests.Retry", "retriesAfterAFailure()", "0.500"),
    ]


@pytest.mark.parametrize(
    ("result", "failed", "skipped"),
    [
        ("Passed", False, False),
        ("Expected Failure", False, False),
        ("Failed", True, False),
        ("Skipped", False, True),
    ],
)
def test_each_result_maps_to_its_junit_outcome(result, failed, skipped):
    (element,) = junit_cases(report(case("PushTests/sends()", result=result)))

    assert (element.find("failure") is not None, element.find("skipped") is not None) == (
        failed,
        skipped,
    )


def test_a_failure_keeps_its_messages():
    failing = case(
        "PushTests/sends()",
        result="Failed",
        children=[{"nodeType": "Failure Message", "name": "Expectation failed: 1 == 2"}],
    )

    (element,) = junit_cases(report(failing))

    assert element.find("failure").get("message") == "Expectation failed: 1 == 2"


def test_input_without_test_nodes_is_refused():
    with pytest.raises(xcresult_junit.TestResultFormatError, match="testNodes"):
        xcresult_junit.test_cases({"devices": []})
