"""The OpenAPI document is the contract the web client is generated from."""

import json

import pytest

from crosstune import vocabulary
from crosstune.main import create_app
from crosstune.ops import openapi
from crosstune.schemas.common import MAX_CASCADED_ROWS


def test_openapi_lists_every_public_route() -> None:
    paths = set(create_app().openapi()["paths"])
    assert {
        "/v1/me",
        "/v1/region",
        "/v1/sync/push",
        "/v1/sync/pull",
        "/v1/sync/events",
        "/v1/links/resolve",
        "/v1/recordings/{recording_id}/upload-slot",
        "/v1/recordings/{recording_id}/uploaded",
        "/v1/recordings/{recording_id}/retry",
        "/v1/recordings/{recording_id}/download",
    } <= paths
    assert "/healthz" not in paths
    assert "/v1/webhooks/clerk" not in paths


def test_openapi_is_deterministic() -> None:
    assert create_app().openapi() == create_app().openapi()


def test_openapi_types_every_table_row() -> None:
    schemas = create_app().openapi()["components"]["schemas"]
    assert {
        "TuneRow",
        "UserTuneRow",
        "RecordingLinkRow",
        "RecordingRow",
        "RecordingLoopRow",
        "PlaceRow",
        "ListRow",
        "ListItemRow",
        "UserSettingsRow",
        "PlayEventRow",
        "PracticeSessionRow",
        "ScanViewRow",
        "StatusChangeRow",
    } <= set(schemas)


def test_openapi_documents_validation_failures_as_problems() -> None:
    doc = create_app().openapi()
    content = doc["paths"]["/v1/sync/push"]["post"]["responses"]["422"]["content"]
    assert list(content) == ["application/problem+json"]
    assert content["application/problem+json"]["schema"]["$ref"].endswith("/Problem")
    assert "HTTPValidationError" not in doc["components"]["schemas"]


def test_openapi_documents_the_recording_states_a_client_branches_on() -> None:
    responses = create_app().openapi()["paths"]["/v1/recordings/{recording_id}/upload-slot"][
        "post"
    ]["responses"]
    for status in ("409", "413", "503"):
        content = responses[status]["content"]
        assert list(content) == ["application/problem+json"]
        assert content["application/problem+json"]["schema"]["$ref"].endswith("/Problem")


def test_openapi_documents_retry_after_on_every_rate_limit() -> None:
    paths = create_app().openapi()["paths"]
    for path, method in (("/v1/links/search", "post"), ("/v1/links/resolve", "post")):
        header = paths[path][method]["responses"]["429"]["headers"]["Retry-After"]
        assert header["required"] is False
        assert header["schema"] == {"type": "string"}


def test_openapi_rows_carry_a_required_discriminator() -> None:
    schemas = create_app().openapi()["components"]["schemas"]
    assert "table" in schemas["TunePullRow"]["required"]
    assert "table" in schemas["TuneChangeResult"]["required"]


def test_openapi_publishes_every_vocabulary_as_a_named_enum() -> None:
    schemas = create_app().openapi()["components"]["schemas"]
    for enum in (
        vocabulary.Instrument,
        vocabulary.TuneStatus,
        vocabulary.Mode,
        vocabulary.TimeSignature,
        vocabulary.Provider,
        vocabulary.AudioQuality,
        vocabulary.PlayFirst,
        vocabulary.RecordingSource,
        vocabulary.RecordingState,
        vocabulary.PlayContext,
        vocabulary.IsolateEffect,
    ):
        assert schemas[enum.__name__]["enum"] == [member.value for member in enum], enum.__name__
        assert schemas[enum.__name__]["type"] == "string"


def test_openapi_publishes_every_limit_on_its_row() -> None:
    schemas = create_app().openapi()["components"]["schemas"]
    rows = {
        "tunes": "TuneRow",
        "user_tunes": "UserTuneRow",
        "lists": "ListRow",
        "recording_links": "RecordingLinkRow",
        "recordings": "RecordingRow",
        "recording_loops": "RecordingLoopRow",
        "places": "PlaceRow",
    }
    for table, fields in vocabulary.LIMITS.items():
        properties = schemas[rows[table]]["properties"]
        for field, limit in fields.items():
            prop = properties[field]
            candidates = [prop, *prop.get("anyOf", []), prop.get("items", {})]
            assert limit in {c.get("maxLength") for c in candidates}, f"{table}.{field}"


def test_openapi_types_each_instrument_in_the_tunings_map() -> None:
    doc = create_app().openapi()

    def resolve(schema: dict) -> dict:
        if "anyOf" in schema:
            schema = next(s for s in schema["anyOf"] if s.get("type") != "null")
        while "$ref" in schema:
            schema = doc["components"]["schemas"][schema["$ref"].rsplit("/", 1)[-1]]
        return schema

    tunings = resolve(doc["components"]["schemas"]["TuneRow"]["properties"]["tunings"])
    assert set(tunings["properties"]) == {i.value for i in vocabulary.Instrument}
    assert "capo" not in resolve(tunings["properties"]["violin"])["properties"]
    assert "capo" in resolve(tunings["properties"]["five_string_banjo"])["properties"]


def test_openapi_publishes_event_data_for_clients() -> None:
    schemas = create_app().openapi()["components"]["schemas"]
    assert {"PlayEventData", "PracticeSessionData", "ScanViewData"} <= set(schemas)


def test_openapi_publishes_recording_ranges() -> None:
    properties = create_app().openapi()["components"]["schemas"]["RecordingData"]["properties"]
    assert properties["speed_percent"]["minimum"] == vocabulary.SPEED_PERCENT_MIN
    assert properties["speed_percent"]["maximum"] == vocabulary.SPEED_PERCENT_MAX
    assert properties["pitch_cents"]["minimum"] == vocabulary.PITCH_CENTS_MIN
    assert properties["pitch_cents"]["maximum"] == vocabulary.PITCH_CENTS_MAX
    for name in ("isolate_pan_start", "isolate_pan_end"):
        assert properties[name]["minimum"] == vocabulary.ISOLATE_PAN_MIN
        assert properties[name]["maximum"] == vocabulary.ISOLATE_PAN_MAX
    for name in ("isolate_low_hz", "isolate_high_hz"):
        assert properties[name]["minimum"] == vocabulary.ISOLATE_HZ_MIN
        assert properties[name]["maximum"] == vocabulary.ISOLATE_HZ_MAX


def test_a_tune_row_always_carries_its_modes() -> None:
    row = create_app().openapi()["components"]["schemas"]["TuneRow"]
    assert "modes" in row["required"]
    assert row["properties"]["modes"]["type"] == "array"
    assert not {"feel", "mode"} & set(row["properties"])


# Each route that can refuse because its account is busy or over a limit, so a generated
# client has a type for the refusal and reads its Retry-After.
REFUSING_ROUTES = [
    ("post", "/v1/sync/push", "429"),
    ("get", "/v1/sync/pull", "429"),
    ("get", "/v1/sync/events", "429"),
    ("post", "/v1/me/notices", "429"),
    ("delete", "/v1/me", "429"),
    ("post", "/v1/recordings/{recording_id}/upload-slot", "429"),
    ("post", "/v1/recordings/{recording_id}/uploaded", "429"),
    ("post", "/v1/recordings/{recording_id}/uploaded-with-token", "429"),
    ("post", "/v1/recordings/{recording_id}/retry", "429"),
    ("post", "/v1/recordings/{recording_id}/retry", "413"),
    ("post", "/v1/scans/{scan_id}/upload-slot", "429"),
    ("post", "/v1/scans/{scan_id}/uploaded", "429"),
]


@pytest.mark.parametrize(("method", "path", "status"), REFUSING_ROUTES)
def test_openapi_documents_each_limit_refusal(method: str, path: str, status: str) -> None:
    responses = create_app().openapi()["paths"][path][method]["responses"]
    assert status in responses
    if status == "429":
        assert "Retry-After" in responses[status]["headers"]


def test_openapi_publishes_split_size_range() -> None:
    prop = create_app().openapi()["components"]["schemas"]["RecordingRow"]["properties"][
        "split_size"
    ]
    candidates = [prop, *prop.get("anyOf", [])]
    assert vocabulary.MIN_SPLIT_PIECES in {c.get("minimum") for c in candidates}
    assert vocabulary.MAX_SPLIT_PIECES in {c.get("maximum") for c in candidates}


def test_export_is_the_openapi_document_with_a_trailing_newline() -> None:
    exported = openapi.render()
    assert exported.endswith("}\n")
    assert json.loads(exported) == create_app().openapi()


@pytest.mark.parametrize(
    ("name", "value"),
    [
        ("TombstoneUrl", vocabulary.TOMBSTONE_URL),
        ("MaxCascadedRows", MAX_CASCADED_ROWS),
        ("CascadingTables", ["tunes", "user_tunes", "lists", "recordings"]),
    ],
)
def test_openapi_publishes_each_constant(name: str, value: object) -> None:
    schema = create_app().openapi()["components"]["schemas"][name]
    assert schema["const"] == value


def test_openapi_publishes_the_cascade_edges_with_recordings_unfiled_under_a_tune() -> None:
    edges = create_app().openapi()["components"]["schemas"]["CascadeEdges"]["const"]
    assert {
        "parent": "tunes",
        "child": "recordings",
        "column": "tune_id",
        "action": "unfile",
    } in edges
    assert {"parent": "tunes", "child": "scans", "column": "tune_id", "action": "delete"} in edges
    assert {
        "parent": "recordings",
        "child": "recording_loops",
        "column": "recording_id",
        "action": "delete",
    } in edges
    assert {
        "parent": "user_tunes",
        "child": "list_items",
        "column": "user_tune_id",
        "action": "delete",
    } in edges
