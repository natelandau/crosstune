import { page } from 'vitest/browser'
import { expect, it } from 'vitest'
import { importSheet, mountImport } from '../../test/importSheet'
import { workbookOf } from '../../test/workbookFile'
import { BACK } from '../../ui/confirmCopy'
import { CHOOSE_A_TAB, COLUMNS, tabsText } from './importCopy'

it('a workbook with two tabs asks which one', async () => {
  await page.viewport(390, 844)
  mountImport()
  const workbook = workbookOf({
    rows: '<row><c t="str"><v>Tune</v></c></row><row><c t="str"><v>Lost Girl</v></c></row>',
    targets: ['tab.xml', 'tab.xml'],
  })
  await importSheet.drop(new File([workbook], 'My Tunes.xlsx'))
  await expect.element(importSheet.pageNamed(CHOOSE_A_TAB)).toBeVisible()
  await expect.element(importSheet.dialog().getByText(tabsText('My Tunes', 2))).toBeVisible()
  await importSheet.button('Tab 1').click()
  await expect.element(importSheet.pageNamed(COLUMNS)).toBeVisible()
  await importSheet.button(BACK).click()
  await expect.element(importSheet.pageNamed(CHOOSE_A_TAB)).toBeVisible()
})
