import { join, relative } from 'node:path'
import { describe, expect, it } from 'vitest'
import { FAQ } from '../src/components/faq'
import { FEATURES } from '../src/components/features'
import { BILLING, PLAN_CHART, PLAN_FREE, PLAN_PREMIUM } from '../src/components/pricing'
import { dist, htmlFiles, readDist } from './dist'

const text = readDist('/llms.txt')

describe('/llms.txt', () => {
  it('opens with the product name and a one-line summary', () => {
    expect(text).toMatch(/^# Crosstune\n\n> .+\n/)
  })

  it('carries every feature heading, plan price, plan bullet, and question the page shows', () => {
    for (const feature of FEATURES) expect(text).toContain(`### ${feature.heading}`)
    for (const { price } of Object.values(BILLING)) expect(text).toContain(price)
    for (const bullet of [...PLAN_FREE.bullets, ...PLAN_PREMIUM.bullets]) {
      expect(text).toContain(`- ${bullet}`)
    }
    for (const { question, answer } of FAQ) expect(text).toContain(`### ${question}\n\n${answer}`)
  })

  it('carries every row of the plan chart', () => {
    const rows = PLAN_CHART.groups.flatMap((group) => group.rows)
    for (const { feature, free, premium } of rows) {
      expect(text).toContain(`| ${feature} | ${free} | ${premium} |`)
    }
  })

  it('links home', () => {
    expect(text).toContain('](https://crosstune.app/)')
  })

  it('links every help page', () => {
    const paths = htmlFiles(join(dist, 'help')).map((file) =>
      relative(dist, file).replace(/\/index\.html$/, ''),
    )
    expect(paths.length).toBeGreaterThan(0)
    for (const path of paths) expect(text).toContain(`](https://crosstune.app/${path})`)
  })

  it('never says notation', () => {
    expect(text).not.toMatch(/\bnotation\b/i)
  })
})
