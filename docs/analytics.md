# Analytics

`analytics/tracking-plan.json` is the source of truth for every event,
property, enum, and bucket.

## Site and app

- One PostHog project holds the site and the app. Filter every chart by
  `product`, or it mixes two audiences.
- Identify a person only by Clerk user ID, never by email or name.

## Rules

- **Names.** An event name is in the past tense and names the exact
  object, if it has one: `tune_deleted` and `list_deleted`, never
  `item_deleted`.
- **Words.** Name what the person did, never the control they used, its
  label, or a term coined in code. Labels and layouts change, and the
  analytics value outlives them.
- **Stored values.** An enum that copies a stored field, such as
  `tune_status` or `service`, uses the stored value, not its label.
- **Frozen once shipped.** Never rename an event, property, or enum value
  because a label or a name in code changed. PostHog keeps old events
  under the old string, so every chart splits at the rename.
- **Content.** A property that a client sets never carries free text, a
  title, a name, a URL, a file name, or search text. Identify an item
  only by its random UUID.
- **Buckets.** Send a count, a duration, or a size as a bucket from the
  plan, never as the raw number.
- **Web URLs.** A new web route word that is not an ID goes in
  `KEPT_SEGMENTS` in `web/src/usage/scrub.ts`, or charts show it as
  `:id`.
- **First time.** A client never decides that an action is a person's
  first: it cannot see their other devices. Build "first time" in a
  PostHog funnel.
- **No autocapture in the app.** It reads the text of controls, which
  holds the person's own titles and names.
- **Web commands never send.** Nothing in `web/src/commands/` sends an
  event. The code that calls the command does.
