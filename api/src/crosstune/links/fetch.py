"""Bounded reads of pages and JSON bodies from third-party services."""

from __future__ import annotations

import json
import re
from typing import TYPE_CHECKING, Any

if TYPE_CHECKING:
    from collections.abc import Mapping, Sequence

    import httpx2

MAX_JSON_BYTES = 256_000
MAX_PAGE_BYTES = 512_000
# JSON can escape a null character, which a Postgres text column refuses, and a lone surrogate,
# which has no UTF-8 form.
_UNSENDABLE = re.compile("[\x00\ud800-\udfff]")


async def read_page_text(response: httpx2.Response) -> str:
    """Read at most MAX_PAGE_BYTES of a streamed page as text.

    A page is an arbitrary third-party document whose useful data sits near the top, so
    the rest is never downloaded, and bytes that are not UTF-8 never fail the read. Null
    characters are removed.

    Args:
        response: An open streamed response whose status the caller has checked.

    Returns:
        str: The page's first MAX_PAGE_BYTES, decoded.
    """
    chunks: list[bytes] = []
    read = 0
    async for chunk in response.aiter_bytes():
        chunks.append(chunk)
        read += len(chunk)
        if read >= MAX_PAGE_BYTES:
            break
    text = b"".join(chunks)[:MAX_PAGE_BYTES].decode("utf-8", errors="replace")
    # The HTML parser keeps a null character, which a Postgres text column refuses.
    return text.replace("\x00", "")


def remove_unsendable(text: str) -> str:
    """Remove the characters that make a response or a stored row fail, and keep the rest.

    Call it on text a person would miss, where `sendable_text` would drop the whole of it.
    """
    return _UNSENDABLE.sub("", text)


def sendable_text(value: object) -> str | None:
    """Take a non-empty string from a JSON answer that a response can send and a row can store.

    Args:
        value: A field of the answer.

    Returns:
        str | None: The string, or None for any other value and for text that cannot be used.
    """
    if not isinstance(value, str) or not value or _UNSENDABLE.search(value):
        return None
    return value


async def get_json(
    client: httpx2.AsyncClient,
    url: str,
    *,
    params: Mapping[str, str | Sequence[str]] | None = None,
    headers: dict[str, str] | None = None,
    timeout: float,  # noqa: ASYNC109 -- forwarded to httpx2's per-request timeout, not asyncio cancellation
    max_bytes: int = MAX_JSON_BYTES,
) -> Any:
    """Fetch and parse a JSON body from a service the API does not control.

    Args:
        client: The outbound client, which enforces the address policy.
        url: The endpoint to call.
        params: Query parameters, a sequence for a key that repeats.
        headers: Extra request headers, such as a bearer token.
        timeout: The per-request timeout in seconds.
        max_bytes: The largest body to accept.

    Returns:
        Any: The parsed body.

    Raises:
        ValueError: If the body is over `max_bytes`, is not JSON, or nests too deep to parse.
    """
    # Streamed and capped like a page, but a JSON body cut short cannot parse, so one over
    # the cap is refused outright.
    chunks: list[bytes] = []
    read = 0
    async with client.stream(
        "GET", url, params=params, headers=headers, timeout=timeout
    ) as response:
        response.raise_for_status()
        async for chunk in response.aiter_bytes():
            read += len(chunk)
            if read > max_bytes:
                msg = f"response over {max_bytes} bytes"
                raise ValueError(msg)
            chunks.append(chunk)
    try:
        return json.loads(b"".join(chunks))
    except RecursionError:
        msg = "response nested too deep to parse"
        raise ValueError(msg) from None
