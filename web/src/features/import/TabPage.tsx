import { useId, useMemo } from 'react'
import { Group } from '../../ui/form/Group'
import { PressableRow } from '../../ui/PressableRow'
import { isBlankTable } from './blankTable'
import { rowsText, tabsText, TABS_NOTE } from './importCopy'
import { countRowsBelowNames } from './table/columns'
import type { Workbook } from './table/workbook'

/** Asks which tab of a workbook to import. */
export function TabPage({
  title,
  workbook,
  onChoose,
}: {
  title: string
  workbook: Workbook
  onChoose: (index: number) => void
}) {
  const tabs = useMemo(
    () =>
      workbook.tabs.map(({ name, rows }) => ({
        name,
        rowCount: countRowsBelowNames(rows, false),
        isBlank: isBlankTable(rows),
      })),
    [workbook],
  )
  const id = useId()
  return (
    <>
      <p className="t-body px-4 font-semibold wrap-anywhere">{tabsText(title, tabs.length)}</p>
      <p className="t-body text-secondary px-4 pt-1">{TABS_NOTE}</p>
      <Group>
        {tabs.map(({ name, rowCount, isBlank }, index) => (
          <PressableRow
            key={index}
            chevron
            aria-label={name}
            aria-describedby={`${id}-${index}`}
            isDisabled={isBlank}
            onPress={() => onChoose(index)}
            className="py-2.5 data-[disabled]:opacity-40"
          >
            <span className="min-w-0 flex-1">
              <span className="block wrap-anywhere">{name}</span>
              <span id={`${id}-${index}`} className="t-secondary text-secondary block">
                {rowsText(rowCount)}
              </span>
            </span>
          </PressableRow>
        ))}
      </Group>
    </>
  )
}
