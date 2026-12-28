# Link metadata cases

Each case checks how a pasted link's service answer is read: what request the lookup sends, and the title, track title, performer, artwork, item ID, key, mode, and tunings it reads from the answer. No case touches the network. Size limits on a response apply while it is fetched, so each platform's fetcher tests check them.

The case files follow `fixtures/README.md`, with this `input`:

- `url`: the link as pasted.
- `body`: the service's answer. A JSON value for a JSON request, a string for a page. Null when the link sends no request.
- `body_file`: in place of `body`, a page under `pages/`, read as UTF-8.

And this `expected`:

- `request`: null when no request is sent. Otherwise `url` (without a query), `params` (the query parameters), and `kind` (`json` or `html`).
- `title`, `artwork_url`, `provider_ref`: the link after the answer is read. An answer that cannot be read leaves the link as detection and cleanup gave it, with no title or artwork.
- `track_title`, `performer`: the name and the performer of a track, each only if the answer gives it apart from the other. A link to an album and an Internet Archive item give null for the two. A case that leaves one out expects null.
- `key`, `mode`, `tunings`: the link's key, mode, and tunings after the answer is read. A case that leaves them out expects null, null, and `{}`.
