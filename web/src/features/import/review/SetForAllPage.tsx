import { LIST_LIMITS } from '../../../api/vocabulary'
import { Group } from '../../../ui/form/Group'
import { Picker } from '../../../ui/form/Picker'
import { StatusSegmentedControl } from '../../../ui/form/StatusSegmentedControl'
import { TextField } from '../../../ui/form/TextField'
import { LIST_NAME_LABEL } from '../../lists/listsCopy'
import {
  IMPORT_LIST_LABEL,
  IMPORT_STATUS_LABEL,
  importListName,
  mixedStatusHelp,
  NEW_IMPORT_LIST,
  NO_IMPORT_LIST,
} from '../importCopy'
import { NEW_LIST, type ReviewSession } from './useReview'

/** The values for every tune of the import. Each change applies at once. */
export function SetForAllPage({ review }: { review: ReviewSession }) {
  const { rows, status } = review
  return (
    <>
      <Group
        header={IMPORT_STATUS_LABEL}
        plain
        footer={status === null ? mixedStatusHelp(rows.length) : undefined}
      >
        <StatusSegmentedControl
          label={IMPORT_STATUS_LABEL}
          value={status}
          onChange={review.setStatusForAll}
        />
      </Group>
      <Group>
        <Picker
          label={IMPORT_LIST_LABEL}
          value={review.listKey}
          emptyLabel={NO_IMPORT_LIST}
          options={[
            { id: NEW_LIST, label: NEW_IMPORT_LIST },
            ...review.lists.map((list) => ({ id: list.id, label: list.name })),
          ]}
          onChange={review.setListKey}
        />
        {review.listKey === NEW_LIST && (
          <TextField
            label={LIST_NAME_LABEL}
            value={review.listName}
            placeholder={importListName(new Date())}
            maxLength={LIST_LIMITS.name}
            onChange={review.setListName}
          />
        )}
      </Group>
    </>
  )
}
