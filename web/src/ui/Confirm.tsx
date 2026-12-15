import { AnimatePresence } from 'motion/react'
import {
  createContext,
  useCallback,
  useContext,
  useId,
  useEffect,
  useMemo,
  useRef,
  useState,
  type ReactNode,
} from 'react'
import { Dialog, Heading } from 'react-aria-components'
import { CANCEL, OK } from './confirmCopy'
import type { ConfirmAnswer, ConfirmOption } from './confirmQuestion'
import { Checkbox } from './form/Checkbox'
import { useStampedDensity } from '../platform/density'
import { Button } from './Button'
import { PointerOverlay } from './PointerOverlay'
import { Sheet } from './Sheet'
import { TONE_FILL, type ActionTone } from './buttonTone'

export { CANCEL, DELETE, OK } from './confirmCopy'

export interface ConfirmOptions {
  title: string
  message: string
  /** The confirming button's label, a bare action label: Delete, Remove. */
  action: string
  tone?: ActionTone
  /** Aborting withdraws the question, answering no, if it is still the one on screen. */
  signal?: AbortSignal
}

export interface AlertOptions {
  title: string
  message: string
  /** Aborting closes the alert, if it is still the one on screen. */
  signal?: AbortSignal
}

type Confirm = (options: ConfirmOptions) => Promise<boolean>

type ConfirmWithOption = (
  options: ConfirmOptions & { option?: ConfirmOption },
) => Promise<ConfirmAnswer>

type Alert = (options: AlertOptions) => Promise<void>

/** A question, or with `alert` a failure the musician acknowledges with OK alone. */
interface Shown extends ConfirmOptions {
  alert?: boolean
  option?: ConfirmOption
}

type Token = object

interface Owner {
  token: Token
  settle: (answer: ConfirmAnswer) => void
}

const DECLINED: ConfirmAnswer = { confirmed: false, optionSelected: false }

interface ConfirmApi {
  ask: (options: Shown, token: Token) => Promise<ConfirmAnswer>
  /** Answers no and closes the dialog if `token` still owns it. */
  withdraw: (token: Token) => void
}

const ConfirmContext = createContext<ConfirmApi | null>(null)

/**
 * Returns a function that asks a question, destructive unless a tone says otherwise, and resolves
 * true only when the named action is chosen; Cancel, Escape, and the backdrop resolve false.
 */
// eslint-disable-next-line react-refresh/only-export-components
export function useConfirm(): Confirm {
  const ask = useAsk('useConfirm')
  // A plain yes or no has nowhere to report a checked option, so it never shows one.
  return useCallback(
    async (options) => (await ask({ ...options, option: undefined })).confirmed,
    [ask],
  )
}

/**
 * Returns a function that asks a destructive question with an optional checkbox beside its
 * action, unchecked at first, and reports whether it was checked when the action was chosen.
 */
// eslint-disable-next-line react-refresh/only-export-components
export function useConfirmWithOption(): ConfirmWithOption {
  return useAsk('useConfirmWithOption')
}

/** Returns a function that says a failure in an alert with OK alone, resolving once it closes. */
// eslint-disable-next-line react-refresh/only-export-components
export function useAlert(): Alert {
  const ask = useAsk('useAlert')
  return useCallback(
    async (options) => {
      await ask({ ...options, action: OK, alert: true })
    },
    [ask],
  )
}

function useAsk(hook: string): (options: Shown) => Promise<ConfirmAnswer> {
  const api = useContext(ConfirmContext)
  if (!api) throw new Error(`${hook} needs a ConfirmProvider`)
  const { ask, withdraw } = api
  // One token per hook instance, so a declined repeat call still withdraws the open question.
  const [token] = useState<Token>(() => ({}))
  // A question whose asker has gone has no target left to act on, so it answers no.
  useEffect(
    () => () => {
      withdraw(token)
    },
    [withdraw, token],
  )
  return useCallback(
    (options: Shown) => {
      return ask(options, token)
    },
    [ask, token],
  )
}

/** What the dialog shows now: the option, when checked, renames the action and the message. */
function shownText(options: Shown, optionSelected: boolean): { message: string; action: string } {
  const { option } = options
  return option && optionSelected
    ? { message: option.selectedMessage, action: option.selectedAction }
    : { message: options.message, action: options.action }
}

/** The option's checkbox, unchecked until the musician checks it. */
function ConfirmOptionCheckbox({
  option,
  isSelected,
  onChange,
}: {
  option: ConfirmOption
  isSelected: boolean
  onChange: (selected: boolean) => void
}) {
  return <Checkbox label={option.label} showLabel isSelected={isSelected} onChange={onChange} />
}

function PointerAlert({
  options,
  optionSelected,
  onOptionChange,
  onAnswer,
}: {
  options: Shown
  optionSelected: boolean
  onOptionChange: (selected: boolean) => void
  onAnswer: (ok: boolean) => void
}) {
  const { title, option, alert = false, tone = 'danger' } = options
  const { message, action } = shownText(options, optionSelected)
  const messageId = useId()
  return (
    <PointerOverlay
      onOpenChange={(open) => {
        if (!open) onAnswer(false)
      }}
      className="bg-page w-80 max-w-full rounded-(--radius) p-4 shadow-(--shadow-float)"
    >
      <Dialog role="alertdialog" aria-describedby={messageId} className="flex flex-col">
        <Heading slot="title" level={2} className="t-heading pt-1">
          {title}
        </Heading>
        {/* Checking the option rewrites the message, which a description alone never re-reads. */}
        <p id={messageId} aria-live={option && 'polite'} className="t-body text-secondary pt-1">
          {message}
        </p>
        {option && (
          <div className="pt-3">
            <ConfirmOptionCheckbox
              option={option}
              isSelected={optionSelected}
              onChange={onOptionChange}
            />
          </div>
        )}
        {alert ? (
          <div className="flex pt-5">
            <Button
              variant="primary"
              fullWidth
              label={action}
              autoFocus
              onPress={() => onAnswer(true)}
            />
          </div>
        ) : (
          // Two equal shares, so neither choice reads as the default by size alone.
          <div className="flex gap-2 pt-5">
            {/* Focus starts on the default choice: Cancel for a danger or warning question, the
                action for a neutral one, which loses nothing and can be undone. */}
            <div className="flex min-w-0 flex-1">
              <Button
                variant="secondary"
                fullWidth
                label={CANCEL}
                autoFocus={tone !== 'neutral'}
                onPress={() => onAnswer(false)}
              />
            </div>
            <div className="flex min-w-0 flex-1">
              <Button
                variant={TONE_FILL[tone]}
                fullWidth
                label={action}
                autoFocus={tone === 'neutral'}
                onPress={() => onAnswer(true)}
              />
            </div>
          </div>
        )}
      </Dialog>
    </PointerOverlay>
  )
}

/**
 * Owns the one confirmation or failure alert on screen, as an action sheet on touch and an alert
 * on pointer.
 */
export function ConfirmProvider({ children }: { children: ReactNode }) {
  const density = useStampedDensity()
  const [shown, setShown] = useState<{ options: Shown; open: boolean } | null>(null)
  const [optionSelected, setOptionSelected] = useState(false)
  const owner = useRef<Owner | null>(null)

  const ask = useCallback<ConfirmApi['ask']>((options, token) => {
    // A second call before the first is answered is one impatient double press, not a second
    // question, so it declines at once instead of stacking another dialog.
    if (owner.current || options.signal?.aborted) return Promise.resolve(DECLINED)
    return new Promise<ConfirmAnswer>((resolve) => {
      const mine: Owner = {
        token,
        settle: (answer) => {
          options.signal?.removeEventListener('abort', withdrawMine)
          owner.current = null
          setShown((current) => current && { ...current, open: false })
          resolve(answer)
        },
      }
      // Compared by identity, so a later question from the same asker is never closed by an
      // earlier question's signal.
      function withdrawMine() {
        if (owner.current === mine) mine.settle(DECLINED)
      }
      options.signal?.addEventListener('abort', withdrawMine, { once: true })
      owner.current = mine
      setOptionSelected(false)
      setShown({ options, open: true })
    })
  }, [])

  const withdraw = useCallback<ConfirmApi['withdraw']>((token) => {
    if (owner.current?.token === token) owner.current.settle(DECLINED)
  }, [])

  // A provider that goes takes its open question with it, answered no.
  useEffect(
    () => () => {
      owner.current?.settle(DECLINED)
    },
    [],
  )

  const messageId = useId()
  const api = useMemo(() => ({ ask, withdraw }), [ask, withdraw])
  const options = shown?.options
  const onAnswer = (ok: boolean) =>
    owner.current?.settle({
      confirmed: ok,
      optionSelected: ok && options?.option !== undefined && optionSelected,
    })
  const text = options && {
    ...shownText(options, optionSelected),
    tone: options.alert ? undefined : (options.tone ?? 'danger'),
  }

  return (
    <ConfirmContext value={api}>
      {children}
      {density === 'touch' ? (
        <Sheet
          isOpen={shown?.open ?? false}
          onOpenChange={(open) => {
            if (!open) onAnswer(false)
          }}
          title={options?.title ?? ''}
          height="fit"
          describedBy={messageId}
          primary={text && { label: text.action, tone: text.tone, onPress: () => onAnswer(true) }}
          cancel={options?.alert ? null : undefined}
          accessory={
            options?.option && (
              <ConfirmOptionCheckbox
                option={options.option}
                isSelected={optionSelected}
                onChange={setOptionSelected}
              />
            )
          }
        >
          {text && (
            <p
              id={messageId}
              aria-live={options?.option && 'polite'}
              className="t-body text-secondary"
            >
              {text.message}
            </p>
          )}
        </Sheet>
      ) : (
        <AnimatePresence>
          {shown?.open && (
            <PointerAlert
              key="alert"
              options={shown.options}
              optionSelected={optionSelected}
              onOptionChange={setOptionSelected}
              onAnswer={onAnswer}
            />
          )}
        </AnimatePresence>
      )}
    </ConfirmContext>
  )
}
