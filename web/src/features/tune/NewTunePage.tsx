import { useEffect, useRef, useState } from 'react'
import { useLocation, useNavigate } from 'react-router'
import { TUNE_LIMITS } from '../../api/vocabulary'
import { destination } from '../../layout/destinations'
import { BackLink, PaneBar } from '../../layout/PaneBar'
import { tuneHomePath } from '../../layout/tuneHome'
import { ErrorLine } from '../../ui/ErrorLine'
import { TextField } from '../../ui/form/TextField'
import { useFailureReport } from '../../ui/useFailureReport'
import { useLatest } from '../../ui/useLatest'
import { onPageLeave } from '../player/activity'
import { markKeyFocus } from './freshTune'
import { newTuneSource } from './newTuneState'
import { TUNE_TITLE_LABEL } from './tuneFormCopy'
import { TUNE_COLUMN } from './tuneColumn'
import { TUNE_NOT_ADDED, tuneNotAddedMessage } from './tuneScreenCopy'
import { useAddTune } from './useAddTune'

const CATALOG = destination('catalog')

/**
 * The page a new tune starts on: the header with a focused title field and nothing else. Enter
 * creates the tune and the address becomes its page. Leaving the page with text typed creates
 * the tune too and leaves the navigation alone, and closing or hiding its tab creates it as
 * well. An empty or blank title writes nothing.
 */
export function NewTunePage() {
  const navigate = useNavigate()
  const source = newTuneSource(useLocation().state)
  const addTune = useAddTune()
  const [error, setError] = useState<string | null>(null)
  const reportFailure = useFailureReport(setError)
  const [title, setTitle] = useState('')
  // Settled once a create starts, by Enter or by leaving, so nothing creates the tune twice.
  const submitted = useRef(false)
  const mounted = useRef(true)

  /**
   * Creates the tune from the title typed, resolving to its id. Resolves to null with nothing to
   * create, or once a failure is reported.
   */
  const add = async (): Promise<string | null> => {
    const typed = title.trim()
    if (!typed || submitted.current) return null
    submitted.current = true
    setError(null)
    try {
      return await addTune({ title: typed, source })
    } catch (caught) {
      submitted.current = false
      void reportFailure({
        message: TUNE_NOT_ADDED,
        alertMessage: tuneNotAddedMessage(typed),
        cause: caught,
      })
      return null
    }
  }

  // Closing or hiding the tab leaves the page too. The tune is made as the tab goes, best effort
  // since the browser may stop the write, and takes the page's place if the tab comes back.
  const hide = async () => {
    const tuneId = await add()
    if (tuneId && mounted.current) void navigate(tuneHomePath(tuneId), { replace: true })
  }
  const hideRef = useLatest(hide)
  useEffect(() => onPageLeave(() => void hideRef.current()), [hideRef])

  useEffect(() => {
    mounted.current = true
    return () => {
      mounted.current = false
    }
  }, [])

  const addRef = useLatest(add)
  useEffect(
    () => () => {
      // Leaving the page creates what was typed, and the navigation that left it stays.
      void addRef.current()
    },
    [addRef],
  )

  const create = async () => {
    const tuneId = await add()
    // Left while the tune was made: wherever the musician went is kept.
    if (!tuneId || !mounted.current) return
    markKeyFocus(tuneId)
    void navigate(tuneHomePath(tuneId), { replace: true })
  }

  return (
    <div>
      <PaneBar leading={<BackLink to={CATALOG.root} label={CATALOG.label} />} />
      <article>
        <header className="pt-2 pb-5">
          <form
            className={`flex flex-col gap-2 ${TUNE_COLUMN}`}
            onSubmit={(event) => {
              event.preventDefault()
              void create()
            }}
          >
            <TextField
              label={TUNE_TITLE_LABEL}
              standalone
              autoFocus
              value={title}
              onChange={setTitle}
              maxLength={TUNE_LIMITS.title}
              enterKeyHint="done"
            />
            <ErrorLine error={error} place="inline" />
          </form>
        </header>
      </article>
    </div>
  )
}
