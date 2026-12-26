"""Saved places sync as their own rows, and a recording links to one by id."""

from __future__ import annotations

import pytest
from sqlalchemy import event

from crosstune.db.base import new_uuid7, utc_now
from crosstune.models import Place
from crosstune.places.matching import MAX_PLACES_PER_AREA, distance_m
from tests.helpers import (
    T0,
    T1,
    T2,
    change,
    fetch_user_id,
    give_premium,
    pull,
    push,
    recording,
    uid,
)
from tests.test_place_matching import east

pytestmark = pytest.mark.anyio

GALAX = {"lat": 36.6612, "lon": -80.924}


def place(id_: str, at=T0, **data) -> dict:
    fields = {"name": "Porch", **GALAX}
    fields.update(data)
    return change("places", id_, at, **fields)


def spot(**data) -> dict:
    """Recording fields at the Galax point."""
    return {"place_lat": GALAX["lat"], "place_lon": GALAX["lon"], **data}


async def recording_row(client, headers, rec: str) -> dict:
    body = await pull(client, headers)
    [row] = [r["row"] for r in body["rows"] if r["table"] == "recordings" and r["row"]["id"] == rec]
    return row


async def test_push_and_pull_a_saved_place(client, auth_headers) -> None:
    pid = uid()
    [result] = await push(
        client,
        auth_headers("user_a"),
        place(pid, address="1 Main St", apple_place_id="I63802885C9A9C3F0"),
    )
    assert result["status"] == "applied"
    body = await pull(client, auth_headers("user_a"))
    [row] = [r["row"] for r in body["rows"] if r["table"] == "places"]
    assert row["id"] == pid
    assert (row["name"], row["lat"], row["lon"]) == ("Porch", GALAX["lat"], GALAX["lon"])
    assert (row["address"], row["apple_place_id"]) == ("1 Main St", "I63802885C9A9C3F0")
    assert row["deleted_at"] is None
    # Another account never sees it.
    other = await pull(client, auth_headers("user_b"))
    assert [r for r in other["rows"] if r["table"] == "places"] == []


async def test_place_name_is_trimmed_and_required(client, auth_headers) -> None:
    pid = uid()
    [result] = await push(client, auth_headers("user_a"), place(pid, name="  Porch  "))
    assert result["row"]["name"] == "Porch"
    for bad in ("", "   "):
        [result] = await push(client, auth_headers("user_a"), place(uid(), name=bad))
        assert result["status"] == "invalid"
        assert result["reason"].startswith("invalid fields: name")
    [result] = await push(
        client, auth_headers("user_a"), change("places", uid(), T0, lat=1.0, lon=1.0)
    )
    assert result["status"] == "invalid"


async def test_recording_push_links_to_a_live_place(client, auth_headers) -> None:
    pid, rec = uid(), uid()
    await push(client, auth_headers("user_a"), place(pid))
    [result] = await push(
        client,
        auth_headers("user_a"),
        recording(rec, place_id=pid, place_origin="picked", **spot()),
    )
    assert result["status"] == "applied"
    assert result["row"]["place_id"] == pid
    assert result["row"]["place_origin"] == "picked"


async def test_recording_push_with_a_deleted_place_stores_null_place_id(
    client, auth_headers
) -> None:
    pid, rec = uid(), uid()
    await push(client, auth_headers("user_a"), place(pid))
    await push(client, auth_headers("user_a"), change("places", pid, T1, op="delete"))
    [result] = await push(
        client,
        auth_headers("user_a"),
        recording(rec, T2, place_id=pid, place_origin="picked", **spot()),
    )
    assert result["status"] == "applied"
    assert result["row"]["place_id"] is None
    assert result["row"]["place_origin"] == "picked"


async def test_recording_push_with_another_users_place_stores_null_place_id(
    client, auth_headers
) -> None:
    pid, rec = uid(), uid()
    await push(client, auth_headers("user_b"), place(pid))
    [result] = await push(
        client,
        auth_headers("user_a"),
        recording(rec, place_id=pid, place_origin="picked", **spot()),
    )
    assert result["status"] == "applied"
    assert result["row"]["place_id"] is None


async def test_recording_push_with_new_coordinates_and_a_stale_place_id_unlinks(
    client, auth_headers
) -> None:
    pid, rec = uid(), uid()
    await push(client, auth_headers("user_a"), place(pid))
    await push(
        client,
        auth_headers("user_a"),
        recording(rec, place_id=pid, place_origin="picked", **spot()),
    )
    [result] = await push(
        client,
        auth_headers("user_a"),
        recording(rec, T1, place_id=pid, place_origin="picked", place_lat=40.0, place_lon=-75.0),
    )
    assert result["status"] == "applied"
    assert result["row"]["place_id"] is None
    assert result["row"]["place_lat"] == 40.0


async def test_recording_push_with_the_same_coordinates_keeps_the_link(
    client, auth_headers
) -> None:
    pid, rec = uid(), uid()
    await push(client, auth_headers("user_a"), place(pid))
    await push(
        client,
        auth_headers("user_a"),
        recording(rec, place_id=pid, place_origin="picked", **spot()),
    )
    [result] = await push(
        client,
        auth_headers("user_a"),
        recording(rec, T1, label="Renamed", place_id=pid, place_origin="picked", **spot()),
    )
    assert result["row"]["place_id"] == pid


async def test_place_origin_must_be_a_known_value(client, auth_headers) -> None:
    [result] = await push(
        client, auth_headers("user_a"), recording(uid(), place_origin="gps", **spot())
    )
    assert result["status"] == "invalid"
    assert result["reason"].startswith("invalid fields: place_origin")


async def test_place_origin_needs_coordinates(client, auth_headers) -> None:
    [result] = await push(client, auth_headers("user_a"), recording(uid(), place_origin="picked"))
    assert result["status"] == "invalid"
    assert result["reason"].startswith("invalid fields: place_origin")


async def test_a_push_that_omits_the_link_fields_keeps_the_stored_link(
    client, auth_headers
) -> None:
    """A 1.0.0 client never sends place_id or place_origin, and its edits must not unlink."""
    pid, rec = uid(), uid()
    await push(client, auth_headers("user_a"), place(pid))
    await push(
        client,
        auth_headers("user_a"),
        recording(rec, place_id=pid, place_origin="picked", **spot()),
    )
    [result] = await push(
        client, auth_headers("user_a"), recording(rec, T1, label="Edited", **spot())
    )
    assert result["status"] == "applied"
    assert result["row"]["label"] == "Edited"
    assert result["row"]["place_id"] == pid
    assert result["row"]["place_origin"] == "picked"


async def test_an_old_client_move_of_a_linked_recording_unlinks_it(client, auth_headers) -> None:
    pid, rec = uid(), uid()
    await push(client, auth_headers("user_a"), place(pid))
    await push(
        client,
        auth_headers("user_a"),
        recording(rec, place_id=pid, place_origin="picked", **spot()),
    )
    [result] = await push(
        client,
        auth_headers("user_a"),
        recording(rec, T1, place_lat=40.0, place_lon=-75.0, place_accuracy_m=9),
    )
    assert result["row"]["place_id"] is None
    assert result["row"]["place_origin"] == "device"


async def test_a_new_recording_without_an_origin_gets_one_from_its_accuracy(
    client, auth_headers
) -> None:
    device, picked = uid(), uid()
    [result] = await push(
        client, auth_headers("user_a"), recording(device, **spot(place_accuracy_m=12))
    )
    assert result["row"]["place_origin"] == "device"
    [result] = await push(client, auth_headers("user_a"), recording(picked, **spot()))
    assert result["row"]["place_origin"] == "picked"


async def test_an_edit_without_an_origin_keeps_the_stored_origin_at_the_same_point(
    client, auth_headers
) -> None:
    rec = uid()
    await push(client, auth_headers("user_a"), recording(rec, place_origin="file", **spot()))
    [result] = await push(client, auth_headers("user_a"), recording(rec, T1, label="x", **spot()))
    assert result["row"]["place_origin"] == "file"
    [result] = await push(
        client,
        auth_headers("user_a"),
        recording(rec, T2, place_lat=1.0, place_lon=1.0),
    )
    assert result["row"]["place_origin"] == "picked"


async def test_clearing_the_coordinates_clears_the_origin_and_link(client, auth_headers) -> None:
    pid, rec = uid(), uid()
    await push(client, auth_headers("user_a"), place(pid))
    await push(
        client,
        auth_headers("user_a"),
        recording(rec, place_id=pid, place_origin="picked", **spot()),
    )
    [result] = await push(client, auth_headers("user_a"), recording(rec, T1))
    assert result["row"]["place_lat"] is None
    assert result["row"]["place_origin"] is None
    assert result["row"]["place_id"] is None


async def test_deleting_a_place_leaves_no_coordinates_behind(client, auth_headers) -> None:
    pid = uid()
    await push(client, auth_headers("user_a"), place(pid, address="1 Main St"))
    [result] = await push(client, auth_headers("user_a"), change("places", pid, T1, op="delete"))
    row = result["row"]
    assert row["deleted_at"] is not None
    assert (row["address"], row["apple_place_id"]) == (None, None)
    assert (row["lat"], row["lon"]) == (0.0, 0.0)


M_LAT = 1 / 111_195


def recording_near_galax(rec: str, at=T0, *, north_m: float = 0, **data) -> dict:
    """A device recording north of the Galax point by some meters."""
    fields = {
        "place_lat": GALAX["lat"] + north_m * M_LAT,
        "place_lon": GALAX["lon"],
        "place_accuracy_m": 10,
    }
    fields.update(data)
    return recording(rec, at, **fields)


async def test_new_place_links_earlier_recordings_within_30_m(client, auth_headers) -> None:
    near, far, pid = uid(), uid(), uid()
    headers = auth_headers("user_a")
    await push(
        client,
        headers,
        recording_near_galax(near, north_m=20),
        recording_near_galax(far, north_m=40),
    )
    await push(client, headers, place(pid, T1))
    assert (await recording_row(client, headers, near))["place_id"] == pid
    assert (await recording_row(client, headers, far))["place_id"] is None


async def test_new_place_links_more_recordings_than_one_update_holds(
    client, auth_headers, mocker
) -> None:
    mocker.patch("crosstune.places.matching._LINKS_PER_UPDATE", 2)
    recs, pid = [uid() for _ in range(5)], uid()
    headers = auth_headers("user_a")
    await push(client, headers, *(recording_near_galax(r, north_m=i) for i, r in enumerate(recs)))
    await push(client, headers, place(pid, T1))
    for rec in recs:
        assert (await recording_row(client, headers, rec))["place_id"] == pid


async def test_new_place_links_earlier_file_recordings_and_skips_loose_ones(
    client, auth_headers
) -> None:
    filed, loose, pid = uid(), uid(), uid()
    headers = auth_headers("user_a")
    await push(
        client,
        headers,
        recording_near_galax(filed, place_accuracy_m=None, place_origin="file"),
        recording_near_galax(loose, place_accuracy_m=80),
    )
    await push(client, headers, place(pid, T1))
    assert (await recording_row(client, headers, filed))["place_id"] == pid
    assert (await recording_row(client, headers, loose))["place_id"] is None


async def test_new_place_skips_picked_recordings(client, auth_headers) -> None:
    picked, pid = uid(), uid()
    headers = auth_headers("user_a")
    await push(
        client, headers, recording_near_galax(picked, place_accuracy_m=None, place_origin="picked")
    )
    await push(client, headers, place(pid, T1))
    assert (await recording_row(client, headers, picked))["place_id"] is None


async def test_new_place_skips_recordings_inside_two_places(client, auth_headers) -> None:
    rec, first, second, third = uid(), uid(), uid(), uid()
    headers = auth_headers("user_a")
    await push(client, headers, place(first, name="One", lat=GALAX["lat"] + 20 * M_LAT))
    await push(client, headers, place(second, name="Two", lat=GALAX["lat"] - 20 * M_LAT))
    # Inside two places the push matches neither, so the recording starts unlinked.
    await push(client, headers, recording_near_galax(rec))
    assert (await recording_row(client, headers, rec))["place_id"] is None
    await push(client, headers, place(third, T1, name="Three", lat=GALAX["lat"] + 5 * M_LAT))
    assert (await recording_row(client, headers, rec))["place_id"] is None


async def test_new_place_skips_other_accounts_and_deleted_recordings(client, auth_headers) -> None:
    mine, theirs, pid = uid(), uid(), uid()
    await push(client, auth_headers("user_b"), recording_near_galax(theirs))
    await push(client, auth_headers("user_a"), recording_near_galax(mine))
    await push(client, auth_headers("user_a"), change("recordings", mine, T1, op="delete"))
    await push(client, auth_headers("user_a"), place(pid, T2))
    assert (await recording_row(client, auth_headers("user_b"), theirs))["place_id"] is None
    assert (await recording_row(client, auth_headers("user_a"), mine))["place_id"] is None


async def test_moved_place_relinks(client, auth_headers) -> None:
    pid, elsewhere = uid(), uid()
    headers = auth_headers("user_a")
    await push(client, headers, place(pid))
    await push(client, headers, recording_near_galax(elsewhere, place_lat=40.0, place_lon=-75.0))
    assert (await recording_row(client, headers, elsewhere))["place_id"] is None
    await push(client, headers, place(pid, T1, lat=40.0, lon=-75.0))
    assert (await recording_row(client, headers, elsewhere))["place_id"] == pid


async def test_renamed_place_changes_nothing_but_server_seq_of_the_place(
    client, auth_headers
) -> None:
    pid, rec, other = uid(), uid(), uid()
    headers = auth_headers("user_a")
    await push(
        client,
        headers,
        place(pid),
        recording_near_galax(rec),
        recording_near_galax(other, north_m=1),
    )
    # A device recording within the radius that the device unlinked, so a rematch would link it.
    await push(client, headers, recording_near_galax(other, T1, north_m=1, place_id=None))
    assert (await recording_row(client, headers, other))["place_id"] is None
    before = await recording_row(client, headers, rec)
    body = await pull(client, headers)
    [stored] = [r["row"] for r in body["rows"] if r["table"] == "places"]
    await push(client, headers, place(pid, T2, name="Renamed"))
    assert await recording_row(client, headers, rec) == before
    assert (await recording_row(client, headers, other))["place_id"] is None
    body = await pull(client, headers)
    [renamed] = [r["row"] for r in body["rows"] if r["table"] == "places"]
    assert renamed["name"] == "Renamed"
    assert renamed["server_seq"] > stored["server_seq"]


async def test_deleted_place_unlinks_its_recordings_and_keeps_their_names(
    client, auth_headers
) -> None:
    pid, rec = uid(), uid()
    headers = auth_headers("user_a")
    await push(
        client,
        headers,
        place(pid),
        recording_near_galax(rec, place_id=pid, place_name="1 Main St", place_origin="picked"),
    )
    assert (await recording_row(client, headers, rec))["place_id"] == pid
    await push(client, headers, change("places", pid, T1, op="delete"))
    row = await recording_row(client, headers, rec)
    assert row["place_id"] is None
    assert row["place_name"] == "1 Main St"
    assert (row["place_lat"], row["place_lon"]) == (GALAX["lat"], GALAX["lon"])
    assert row["place_origin"] == "picked"


async def test_unlinked_recordings_are_candidates_for_another_place(client, auth_headers) -> None:
    first, second, rec = uid(), uid(), uid()
    headers = auth_headers("user_a")
    await push(client, headers, recording_near_galax(rec))
    await push(client, headers, place(first))
    assert (await recording_row(client, headers, rec))["place_id"] == first
    await push(client, headers, change("places", first, T1, op="delete"))
    assert (await recording_row(client, headers, rec))["place_id"] is None
    await push(client, headers, place(second, T2, name="Second"))
    assert (await recording_row(client, headers, rec))["place_id"] == second


async def test_rematch_bumps_server_seq_and_not_updated_at(client, auth_headers) -> None:
    pid, rec = uid(), uid()
    headers = auth_headers("user_a")
    await push(client, headers, recording_near_galax(rec))
    before = await recording_row(client, headers, rec)
    await push(client, headers, place(pid, T1))
    after = await recording_row(client, headers, rec)
    assert after["place_id"] == pid
    assert after["updated_at"] == before["updated_at"]
    assert after["server_seq"] > before["server_seq"]


async def test_replayed_push_does_not_relink_twice(client, auth_headers) -> None:
    pid, rec = uid(), uid()
    headers = auth_headers("user_a")
    await push(client, headers, recording_near_galax(rec, T1))
    await push(client, headers, place(pid))
    assert (await recording_row(client, headers, rec))["place_id"] == pid
    # The device unlinks the recording, then the place push is delivered again.
    await push(client, headers, recording_near_galax(rec, T2, place_id=None))
    unlinked = await recording_row(client, headers, rec)
    assert unlinked["place_id"] is None
    await push(client, headers, place(pid))
    assert await recording_row(client, headers, rec) == unlinked


async def test_an_old_client_echo_of_the_stored_origin_with_new_coordinates_is_inferred_again(
    client, auth_headers
) -> None:
    """A 1.0.0 client keeps unknown fields from a pull and pushes them back with its edits."""
    pid, rec = uid(), uid()
    headers = auth_headers("user_a")
    await push(client, headers, place(pid), recording_near_galax(rec))
    linked = await recording_row(client, headers, rec)
    assert (linked["place_id"], linked["place_origin"]) == (pid, "device")
    # A hand pick elsewhere: new coordinates, no accuracy, and both link keys echoed.
    [result] = await push(
        client,
        headers,
        recording(rec, T1, place_lat=40.0, place_lon=-75.0, place_origin="device", place_id=pid),
    )
    assert result["row"]["place_origin"] == "picked"
    assert result["row"]["place_id"] is None
    # An echoed origin at the same point is kept.
    [result] = await push(
        client,
        headers,
        recording(rec, T2, label="x", place_lat=40.0, place_lon=-75.0, place_origin="picked"),
    )
    assert result["row"]["place_origin"] == "picked"


async def test_an_old_client_echo_of_an_outdated_link_is_inferred_again(
    client, auth_headers
) -> None:
    """The recording moved to another place after the client last pulled it."""
    old, new, rec = uid(), uid(), uid()
    headers = auth_headers("user_a")
    await push(client, headers, place(old), recording_near_galax(rec))
    await push(client, headers, place(new, name="Barn", lat=40.0, lon=-75.0))
    await push(client, headers, recording_near_galax(rec, T1, place_id=new, place_origin="device"))
    [result] = await push(
        client,
        headers,
        recording(
            rec,
            T2,
            place_name="Town Hall",
            place_lat=41.0,
            place_lon=-76.0,
            place_origin="device",
            place_id=old,
        ),
    )
    assert result["row"]["place_origin"] == "picked"


async def test_an_old_client_repick_at_the_same_point_reads_as_picked(client, auth_headers) -> None:
    """A 1.0.0 hand pick at the recording's own point drops the accuracy and echoes the rest."""
    pid, rec = uid(), uid()
    headers = auth_headers("user_a")
    await push(client, headers, place(pid), recording_near_galax(rec, place_name="12 Main St"))
    linked = await recording_row(client, headers, rec)
    assert (linked["place_id"], linked["place_origin"]) == (pid, "device")
    [result] = await push(
        client,
        headers,
        recording(
            rec, T1, place_name="Fiddlers Hall", place_origin="device", place_id=pid, **spot()
        ),
    )
    assert result["row"]["place_origin"] == "picked"
    assert result["row"]["place_id"] is None
    assert result["row"]["place_name"] == "Fiddlers Hall"


async def test_a_label_edit_at_the_same_point_keeps_the_device_origin(client, auth_headers) -> None:
    pid, rec = uid(), uid()
    headers = auth_headers("user_a")
    await push(client, headers, place(pid), recording_near_galax(rec, place_name="12 Main St"))
    [result] = await push(
        client,
        headers,
        recording_near_galax(
            rec, T1, label="Edited", place_name="12 Main St", place_origin="device", place_id=pid
        ),
    )
    assert result["row"]["place_origin"] == "device"
    assert result["row"]["place_id"] == pid


async def test_the_same_name_without_accuracy_keeps_the_device_origin(client, auth_headers) -> None:
    pid, rec = uid(), uid()
    headers = auth_headers("user_a")
    await push(client, headers, place(pid), recording_near_galax(rec, place_name="12 Main St"))
    [result] = await push(
        client,
        headers,
        recording(
            rec,
            T1,
            label="x",
            place_name="12 Main St",
            place_origin="device",
            place_id=pid,
            **spot(),
        ),
    )
    assert result["row"]["place_origin"] == "device"
    assert result["row"]["place_id"] == pid


async def test_a_search_pick_of_the_place_a_recording_is_linked_to_keeps_the_link(
    client, auth_headers
) -> None:
    pid, rec = uid(), uid()
    headers = auth_headers("user_a")
    await push(client, headers, place(pid), recording_near_galax(rec, north_m=20))
    assert (await recording_row(client, headers, rec))["place_id"] == pid
    [result] = await push(
        client,
        headers,
        recording(rec, T1, place_id=pid, place_origin="picked", **spot()),
    )
    assert result["row"]["place_id"] == pid
    assert result["row"]["place_origin"] == "picked"


async def test_an_upload_moved_to_another_place_without_a_name_stays_picked(
    client, auth_headers
) -> None:
    old, new, rec = uid(), uid(), uid()
    headers = auth_headers("user_a")
    await push(client, headers, place(old), place(new, name="Barn", lat=40.0, lon=-75.0))
    upload = {"source": "upload", "place_origin": "picked"}
    await push(client, headers, recording(rec, place_id=old, **upload, **spot()))
    [result] = await push(
        client,
        headers,
        recording(rec, T1, place_id=new, place_lat=40.0, place_lon=-75.0, **upload),
    )
    assert result["row"]["place_id"] == new
    assert result["row"]["place_origin"] == "picked"


async def test_a_place_id_without_coordinates_is_dropped(client, auth_headers) -> None:
    pid = uid()
    headers = auth_headers("user_a")
    await push(client, headers, place(pid))
    [result] = await push(client, headers, recording(uid(), place_id=pid))
    assert result["status"] == "applied"
    assert result["row"]["place_id"] is None


async def test_a_device_recording_at_a_saved_place_is_linked_on_push_without_apple_maps(
    app, client, auth_headers
) -> None:
    app.state.maps = None
    pid, rec, filed, picked, loose = uid(), uid(), uid(), uid(), uid()
    headers = auth_headers("user_a")
    await push(client, headers, place(pid))
    results = await push(
        client,
        headers,
        recording_near_galax(rec, T1),
        recording_near_galax(filed, T1, place_accuracy_m=None, place_origin="file"),
        recording_near_galax(picked, T1, place_accuracy_m=None, place_origin="picked"),
        recording_near_galax(loose, T1, place_accuracy_m=80),
    )
    linked = {r["row"]["id"]: r["row"]["place_id"] for r in results}
    assert linked == {rec: pid, filed: pid, picked: None, loose: None}
    row = await recording_row(client, headers, rec)
    assert row["place_id"] == pid
    assert row["place_name"] is None


async def test_deleting_a_place_links_recordings_it_shared_with_a_nearby_place(
    client, auth_headers
) -> None:
    first, second, rec = uid(), uid(), uid()
    headers = auth_headers("user_a")
    await push(client, headers, place(first, name="One", lat=GALAX["lat"] + 20 * M_LAT))
    await push(client, headers, place(second, name="Two", lat=GALAX["lat"] - 20 * M_LAT))
    await push(client, headers, recording_near_galax(rec))
    before = await recording_row(client, headers, rec)
    assert before["place_id"] is None
    await push(client, headers, change("places", first, T1, op="delete"))
    after = await recording_row(client, headers, rec)
    assert after["place_id"] == second
    assert after["server_seq"] > before["server_seq"]
    assert after["updated_at"] == before["updated_at"]


async def test_a_push_that_missed_a_server_link_keeps_it(client, auth_headers) -> None:
    """A device that has not pulled the server's link pushes null for it with its next edit."""
    pid, rec = uid(), uid()
    headers = auth_headers("user_a")
    await push(client, headers, recording_near_galax(rec))
    await push(client, headers, place(pid))
    assert (await recording_row(client, headers, rec))["place_id"] == pid
    [result] = await push(
        client,
        headers,
        recording_near_galax(rec, T1, label="Edited", place_id=None, place_origin="device"),
    )
    assert result["row"]["label"] == "Edited"
    assert result["row"]["place_id"] == pid


async def test_a_new_upload_without_an_origin_or_a_name_reads_as_from_the_file(
    client, auth_headers
) -> None:
    rec = uid()
    [result] = await push(client, auth_headers("user_a"), recording(rec, source="upload", **spot()))
    assert result["row"]["place_origin"] == "file"


async def test_moving_a_place_links_recordings_it_shared_with_a_nearby_place(
    client, auth_headers
) -> None:
    first, second, rec = uid(), uid(), uid()
    headers = auth_headers("user_a")
    await push(client, headers, place(first, name="One", lat=GALAX["lat"] + 20 * M_LAT))
    await push(client, headers, place(second, name="Two", lat=GALAX["lat"] - 20 * M_LAT))
    await push(client, headers, recording_near_galax(rec))
    assert (await recording_row(client, headers, rec))["place_id"] is None
    await push(client, headers, place(first, T1, name="One", lat=40.0, lon=-75.0))
    assert (await recording_row(client, headers, rec))["place_id"] == second


async def _cluster_push_statements(client, headers, engine, size: int, op: str) -> int:
    """Statements one push runs to move or delete every place of a stacked cluster."""
    places = [uid() for _ in range(size)]
    await push(
        client,
        headers,
        *(place(p, name=f"P{i}") for i, p in enumerate(places)),
        *(recording_near_galax(uid(), north_m=i) for i in range(8)),
    )
    if op == "move":
        changes = [
            place(p, T1, name=f"P{i}", lon=GALAX["lon"] + 0.01) for i, p in enumerate(places)
        ]
    else:
        changes = [change("places", p, T1, op="delete") for p in places]
    statements = 0

    def count(*_args) -> None:
        nonlocal statements
        statements += 1

    event.listen(engine.sync_engine, "before_cursor_execute", count)
    try:
        results = await push(client, headers, *changes)
    finally:
        event.remove(engine.sync_engine, "before_cursor_execute", count)
    assert {r["status"] for r in results} == {"applied"}
    return statements


@pytest.mark.parametrize("op", ["move", "delete"])
async def test_a_push_over_a_place_cluster_runs_statements_linear_in_its_changes(
    client, premium_headers, engine, op: str
) -> None:
    small = await _cluster_push_statements(client, await premium_headers("user_a"), engine, 8, op)
    large = await _cluster_push_statements(client, await premium_headers("user_b"), engine, 32, op)
    assert large <= 4 * small, (small, large)


async def _crowd_box_corner(client, headers, verify_session, settings, plan: str) -> None:
    """Store 1,500 saved locations in a corner of the Galax point's match box, beyond its radius."""
    if plan == "premium":
        user_id = await give_premium(client, headers, verify_session, settings)
    else:
        user_id = await fetch_user_id(client, headers)
    now = utc_now()
    verify_session.add_all(
        Place(
            id=new_uuid7(),
            user_id=user_id,
            name="Corner",
            lat=GALAX["lat"] + 29 * M_LAT,
            lon=east(GALAX["lat"], GALAX["lon"], 29),
            created_at=now,
            updated_at=now,
        )
        for _ in range(1_500)
    )
    await verify_session.commit()


@pytest.mark.parametrize(
    ("plan", "applied", "max_calls"),
    [
        pytest.param("premium", 500, 500 * (MAX_PLACES_PER_AREA + 1), id="premium"),
        pytest.param("free", 5, 5 * (MAX_PLACES_PER_AREA + 1), id="free"),
    ],
)
async def test_a_recording_push_beside_a_crowded_box_corner_bounds_its_matching(  # noqa: PLR0913, PLR0917
    client, auth_headers, verify_session, settings, mocker, plan: str, applied: int, max_calls: int
) -> None:
    headers = auth_headers("user_a")
    await _crowd_box_corner(client, headers, verify_session, settings, plan)
    distance = mocker.patch("crosstune.places.matching.distance_m", wraps=distance_m)

    results = await push(client, headers, *(recording_near_galax(uid()) for _ in range(500)))

    assert [r["status"] for r in results].count("applied") == applied
    assert distance.call_count <= max_calls


@pytest.mark.parametrize(
    ("third_accuracy_m", "links"),
    [
        pytest.param(10, False, id="precise fixes past the cap link none"),
        pytest.param(80, True, id="a loose fix does not count toward the cap"),
    ],
)
async def test_an_area_over_the_recording_cap_links_none(
    client, auth_headers, mocker, *, third_accuracy_m: int, links: bool
) -> None:
    mocker.patch("crosstune.places.matching.MAX_RECORDINGS_PER_AREA", 2)
    first, second, third, pid = uid(), uid(), uid(), uid()
    headers = auth_headers("user_a")
    await push(
        client,
        headers,
        recording_near_galax(first),
        recording_near_galax(second, north_m=1),
        recording_near_galax(third, north_m=2, place_accuracy_m=third_accuracy_m),
    )
    await push(client, headers, place(pid, T1))
    for rec in (first, second):
        linked = (await recording_row(client, headers, rec))["place_id"]
        assert linked == (pid if links else None)
