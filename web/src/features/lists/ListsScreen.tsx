import { ListMusic, Plus } from 'lucide-react'
import { useNavigate } from 'react-router'
import { ADD_LIST, NO_LISTS_HINT, NO_LISTS_TITLE } from './listsCopy'
import { useListsScreen } from './useListsScreen'
import { destination } from '../../layout/destinations'
import { RootBar } from '../../layout/RootBar'
import { Button } from '../../ui/Button'
import { IconButton } from '../../ui/IconButton'
import { useConfirm } from '../../ui/Confirm'
import { EmptyState, EmptyStateSlot } from '../../ui/EmptyState'
import { ErrorLine } from '../../ui/ErrorLine'
import { RowList } from '../../ui/RowList'
import { ListNameSheet } from './ListNameSheet'
import { useListNameLauncher } from './listNameLauncher'
import { ListRow } from './ListRow'
import { usePlayableLists } from './usePlayableLists'
import { useRecordState } from '../capture/RecordState'
import { usePlaybackQueue } from '../player/usePlaybackQueue'
import { useAction } from '../../ui/useAction'
import { useHadContent } from '../../ui/useHadContent'

const LISTS = destination('lists')
const NOTHING: ReadonlySet<string> = new Set()

/** Every list, each opening in the content column, with Add for a new one. */
export function ListsScreen() {
  const navigate = useNavigate()
  const confirm = useConfirm()
  const { lists, error, naming, setNaming, remove } = useListsScreen({ confirm })
  const hadLists = useHadContent(Boolean(lists && lists.length > 0))
  const hadNoLists = useHadContent(lists?.length === 0)
  const playback = usePlaybackQueue()
  const recording = useRecordState().recording
  const readable = usePlayableLists()
  // A recording under way holds the audio, so no list starts until it ends.
  const playable = recording ? NOTHING : readable
  const played = useAction()
  const add = useListNameLauncher().open

  return (
    <>
      <RootBar
        title={LISTS.label}
        actions={<IconButton icon={Plus} label={ADD_LIST} onPress={add} />}
      />
      <ErrorLine error={error ?? played.error} place="bar" />
      <EmptyStateSlot show={lists?.length === 0}>
        <EmptyState
          key="no-lists"
          placeholder="list"
          arriving={hadLists}
          icon={ListMusic}
          title={NO_LISTS_TITLE}
          hint={NO_LISTS_HINT}
          action={<Button variant="primary" label={ADD_LIST} onPress={add} />}
        />
      </EmptyStateSlot>
      {lists && lists.length > 0 && (
        <RowList
          label={LISTS.label}
          arriving={hadNoLists}
          onAction={(key) => void navigate(`${LISTS.root}/${String(key)}`)}
        >
          {lists.map((list) => (
            <ListRow
              key={list.id}
              list={list}
              playable={playable?.has(list.id)}
              onPlay={(options) => played.run(() => playback.startList(list.id, options))}
              onRename={() => setNaming({ kind: 'rename', listId: list.id, name: list.name })}
              onDelete={() => void remove(list)}
            />
          ))}
        </RowList>
      )}
      <ListNameSheet target={naming} onClose={() => setNaming(null)} />
    </>
  )
}
