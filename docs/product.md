# Crosstune

<!-- impeccable:product-schema 1 -->

Crosstune is a tune catalog, recorder, and practice app for musicians who
learn by ear. Each tune holds its status, its recordings, and its links.
From that catalog a musician records, practices, and builds lists, with
or without a network connection.

## Why it exists

Musicians who learn by ear learn from recordings and from other players.
The tools they have do not fit that:

- Tune lists live on paper, sorted by key, with a separate list of tunes to
  learn.
- Recordings of tunes land in a general voice memo app, mixed with
  everything else and hard to find.
- A musician's own recording of a tune and the streaming versions live in
  different apps.
- Slowing a recording down, shifting its pitch, and looping the hard part
  need yet another app.
- Set lists and practice lists live on paper or in a notes app, apart from
  the recordings.

## Who it is for

- Musicians who learn by ear, in old-time, bluegrass, Irish, klezmer, and
  other folk traditions, alone and with other musicians.

## What it promises

- A native app for iPhone, iPad, and Mac, and a native Android app, not
  built yet. An installable web app for every browser, Android
  included.
- An account is for syncing. Premium is for unlimited recordings and more
  photo pages. Neither needs the other. The Apple app works without an
  account, on that device only. The web client needs an account.
- Tuning fields and filters appear only for the instruments the musician
  plays.
- A setting syncs unless it describes the device.

## Plans

- Everyone starts on the free plan, with or without an account. No
  trials.
- Free: every feature but Split, with limits on recordings, photo pages
  read by AI, and synced storage. Premium: Split, no recording limit, and
  higher limits for the rest.
- One subscription covers every device, at the same price on the web and
  in the App Store.
- A feature the person's plan does not include stays visible. Tapping it
  opens the Plan sheet.

## Constraints for every release

- Phone first. A screen used with an instrument in hand works one-handed
  and in poor light. A recording of any tune plays within two taps of the
  catalog.
- Offline. The catalog is readable and editable with no signal.
- A tune holds only musical details. The user's record of it holds
  everything personal, such as status and notes, so a shared catalog can
  be added later without a rewrite.
- A title never identifies a tune. Nothing merges, skips, or links tunes
  in the catalog by title until the musician confirms that they are the
  same tune.
- No sign-up before a free feature or a purchase in the Apple app. App
  Review rejects it (guideline 5.1.1(v)). An account offer says what an
  account adds: the catalog on every device.
- No invented proof. No testimonial, review, press quote, or user count in
  any copy until a real one exists.

## Platform

adaptive

## Glossary

Tune and violin (`CLAUDE.md`, Naming) are the words that players of every
folk tradition, and non-native English speakers, understand first. Tuning
values keep their traditional names.

| Term           | Meaning                                                                                                                                                                                     |
| -------------- | ------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| Tune           | The catalog entity: a piece a musician plays, with or without words. A sung piece is a tune of type Song.                                                                                   |
| Key            | The tonal center, such as D or A. Different players use different keys for one tune.                                                                                                        |
| Mode           | The scale flavor: major, minor, mixolydian, dorian, or modal, a tune between minor and mixolydian. A tune can change mode between parts.                                                    |
| Type           | The tune's form, such as reel, jig, slip jig, breakdown, or waltz. It usually fixes the time signature.                                                                                     |
| Tuning         | The string tuning and capo for one instrument on a tune or a recording: cross-tuning (AEAE) on violin, double C on 5-string banjo, DADGAD capo 2 on guitar. The product name comes from it. |
| Crooked        | A tune with an irregular number of beats or measures in a part.                                                                                                                             |
| Part structure | The order and repeats of a tune's sections: AABB, AABBCC.                                                                                                                                   |
| Status         | Known, learning, or want to learn. Want to learn is labeled "Unknown".                                                                                                                      |
| Scan           | One image attached to a tune: written music, a lyric sheet, or handwritten notes. Never notation, which names only the first.                                                               |
