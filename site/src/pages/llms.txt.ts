// /llms.txt: the home page's facts as plain Markdown for AI assistants and agents, built from the
// same copy the page shows so the two never disagree.
import { APP_STORE_URL, APP_URL, NATE_EMAIL, SITE_URL, SUPPORT_EMAIL } from '../components/actions'
import { FAQ } from '../components/faq'
import { FEATURES, PLATFORMS, PLATFORMS_BODY } from '../components/features'
import { HERO_LEDE, HERO_LEDE_LEAD, HERO_TITLE } from '../components/hero'
import { MAKER_BAND } from '../components/maker'
import { BILLING, PLAN_CHART, PLAN_FREE, PLAN_PREMIUM, PRICING_LEDE } from '../components/pricing'
import { PROBLEM_BODY } from '../components/problem'
import { HOME_DESCRIPTION } from '../components/seo'

const list = (items: readonly string[]) => items.map((item) => `- ${item}`).join('\n')

const tableRow = (...cells: string[]) => `| ${cells.join(' | ')} |`

const planChart = () =>
  [
    tableRow('', PLAN_CHART.plans.free, PLAN_CHART.plans.premium),
    tableRow('---', '---', '---'),
    ...PLAN_CHART.groups.flatMap(({ name, rows }) => [
      tableRow(`**${name}**`, '', ''),
      ...rows.map(({ feature, free, premium }) => tableRow(feature, free, premium)),
    ]),
  ].join('\n')

function llmsText(): string {
  return (
    [
      '# Crosstune',
      `> ${HERO_TITLE}. ${HERO_LEDE_LEAD} ${HERO_LEDE}`,
      HOME_DESCRIPTION,
      PROBLEM_BODY,
      '## Features',
      ...FEATURES.map((feature) =>
        [`### ${feature.heading}`, feature.body, feature.points ? list(feature.points) : '']
          .filter(Boolean)
          .join('\n\n'),
      ),
      '## Platforms',
      PLATFORMS_BODY,
      list(PLATFORMS.map(({ name, detail }) => `${name}: ${detail}`)),
      '## Pricing',
      PRICING_LEDE,
      `### ${PLAN_FREE.name}: ${PLAN_FREE.price}, ${PLAN_FREE.per}`,
      list(PLAN_FREE.bullets),
      `### ${PLAN_PREMIUM.name}: ${BILLING.yearly.price} ${BILLING.yearly.per}, or ${BILLING.monthly.price} ${BILLING.monthly.per}`,
      list(PLAN_PREMIUM.bullets),
      `### ${PLAN_CHART.name}`,
      planChart(),
      '## Questions',
      ...FAQ.map(({ question, answer }) => `### ${question}\n\n${answer}`),
      '## Who built it',
      `Nate, a fiddle player in New York's old-time scene and a member of the ${MAKER_BAND.name} (${MAKER_BAND.url}). Feedback: ${NATE_EMAIL}.`,
      '## Links',
      list([
        `[Home](${SITE_URL}/): features, pricing, and sign-up`,
        `[Sign in](${APP_URL}): the web app`,
        `[Crosstune on the App Store](${APP_STORE_URL}): the iPhone and iPad app`,
        `[Import your tunes](${SITE_URL}/help/import): bring a song list from photos, Google Sheets, pasted text, a playlist, or a file`,
        `[Import from photos](${SITE_URL}/help/import/photos): take a photo of a handwritten or printed list, and what is sent to AI`,
        `[Import from Google Sheets](${SITE_URL}/help/import/google-sheets): choose a sheet, and what Google asks`,
        `[Paste a song list](${SITE_URL}/help/import/paste): lists, spreadsheet cells, and links to tracks`,
        `[Import a playlist](${SITE_URL}/help/import/playlists): playlists on Apple Music and TIDAL`,
        `[Import from a file](${SITE_URL}/help/import/files): Excel, CSV, and text files, and how to export from other apps`,
        `[Use the tuner](${SITE_URL}/help/tuner): read the tuner and tune an upright bass`,
        `[Support](${SITE_URL}/support): help and contact, ${SUPPORT_EMAIL}`,
        `[Privacy policy](${SITE_URL}/privacy)`,
        `[Terms of use](${SITE_URL}/terms)`,
      ]),
    ].join('\n\n') + '\n'
  )
}

export const GET = () =>
  new Response(llmsText(), { headers: { 'Content-Type': 'text/plain; charset=utf-8' } })
