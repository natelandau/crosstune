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
  /** Waits for its turn behind an open dialog, where a question is declined. */
  waits?: boolean
  option?: ConfirmOption
}

type Token = object

interface Owner {
  token?: Token
  settle: (answer: ConfirmAnswer) => void
}

/** A failure alert held until the dialogs before it have closed. */
interface WaitingAlert {
  options: Shown
  resolve: (answer: ConfirmAnswer) => void
}

const DECLINED: ConfirmAnswer = { confirmed: false, optionChosen: false }

interface ConfirmApi {
  /** Without a `token`, no unmounting component withdraws the dialog. */
  ask: (options: Shown, token?: Token) => Promise<ConfirmAnswer>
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
  // A plain yes or no has nowhere to report the option, so it never shows one.
  return useCallback(
    async (options) => (await ask({ ...options, option: undefined })).confirmed,
    [ask],
  )
}

/**
 * Returns a function that asks a question with two ways to go ahead, and reports which was
 * chosen.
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

/**
 * Like `useAlert`, for a failure that must be read whatever else happens: it waits while another
 * dialog is open, and stays when the component that raised it unmounts. Screens report through
 * `useFailureReport`, which picks between this and their own error line.
 */
// eslint-disable-next-line react-refresh/only-export-components
export function useFailureAlert(): (options: Omit<AlertOptions, 'signal'>) => Promise<void> {
  const { ask } = useConfirmApi('useFailureAlert')
  return useCallback(
    async (options) => {
      await ask({ ...options, action: OK, alert: true, waits: true })
    },
    [ask],
  )
}

function useConfirmApi(hook: string): ConfirmApi {
  const api = useContext(ConfirmContext)
  if (!api) throw new Error(`${hook} needs a ConfirmProvider`)
  return api
}

function useAsk(hook: string): (options: Shown) => Promise<ConfirmAnswer> {
  const { ask, withdraw } = useConfirmApi(hook)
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

type OnAnswer = (confirmed: boolean, optionChosen?: boolean) => void

/**
 * The two ways to go ahead, stacked at full width so each label can say all it does. A neutral
 * option is the quieter one, so it takes no fill.
 */
function StackedActions({
  options: { action, tone = 'danger' },
  option,
  onAnswer,
}: {
  options: Shown
  option: ConfirmOption
  onAnswer: OnAnswer
}) {
  const optionTone = option.tone ?? tone
  return (
    <>
      <Button variant={TONE_FILL[tone]} fullWidth label={action} onPress={() => onAnswer(true)} />
      <Button
        variant={optionTone === 'neutral' ? 'secondary' : TONE_FILL[optionTone]}
        fullWidth
        label={option.action}
        onPress={() => onAnswer(true, true)}
      />
    </>
  )
}

function PointerAlert({ options, onAnswer }: { options: Shown; onAnswer: OnAnswer }) {
  const { title, message, action, tone = 'danger', option, alert = false } = options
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
        <p id={messageId} className="t-body text-secondary pt-1">
          {message}
        </p>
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
        ) : option ? (
          <div className="flex flex-col gap-2 pt-5">
            <StackedActions options={options} option={option} onAnswer={onAnswer} />
            {/* Focus starts here, so Return never goes ahead. */}
            <Button
              variant="secondary"
              fullWidth
              label={CANCEL}
              autoFocus
              onPress={() => onAnswer(false)}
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
  const owner = useRef<Owner | null>(null)
  const waiting = useRef<WaitingAlert[]>([])
  // True from a dialog's first render until its exit has ended.
  const onPage = useRef(false)

  const present = useCallback(({ options, resolve }: WaitingAlert, token?: Token) => {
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
    setShown({ options, open: true })
  }, [])

  // Run once a dialog has left the page, so a double press on its button never closes the next
  // alert unread.
  const presentNext = useCallback(() => {
    if (owner.current) return
    onPage.current = false
    const next = waiting.current.shift()
    if (next) present(next)
  }, [present])

  // A question withdrawn before it rendered has no exit to wait for.
  useEffect(() => {
    if (shown?.open) onPage.current = true
    else if (!onPage.current) presentNext()
  }, [shown, presentNext])

  // A density change swaps the overlay, and one removed during its exit never reports leaving.
  useEffect(() => presentNext(), [density, presentNext])

  const ask = useCallback<ConfirmApi['ask']>(
    (options, token) => {
      if (options.signal?.aborted) return Promise.resolve(DECLINED)
      if (options.waits && (owner.current || onPage.current)) {
        return new Promise((resolve) => waiting.current.push({ options, resolve }))
      }
      // A second call before the first is answered is one impatient double press, not a second
      // question, so it declines at once instead of stacking another dialog.
      if (owner.current) return Promise.resolve(DECLINED)
      return new Promise((resolve) => present({ options, resolve }, token))
    },
    [present],
  )

  const withdraw = useCallback<ConfirmApi['withdraw']>((token) => {
    if (owner.current?.token === token) owner.current.settle(DECLINED)
  }, [])

  // A provider that goes takes its open question and its waiting alerts with it, answered no.
  useEffect(
    () => () => {
      owner.current?.settle(DECLINED)
      for (const { resolve } of waiting.current.splice(0)) resolve(DECLINED)
    },
    [],
  )

  const messageId = useId()
  const api = useMemo(() => ({ ask, withdraw }), [ask, withdraw])
  const options = shown?.options
  const option = options?.option
  const onAnswer: OnAnswer = (confirmed, optionChosen = false) =>
    owner.current?.settle({ confirmed, optionChosen })
  return (
    <ConfirmContext value={api}>
      {children}
      {density === 'touch' ? (
        <Sheet
          isOpen={shown?.open ?? false}
          onOpenChange={(open) => {
            if (!open) onAnswer(false)
          }}
          onClosed={presentNext}
          title={options?.title ?? ''}
          height="fit"
          describedBy={messageId}
          primary={
            options && !option
              ? {
                  label: options.action,
                  tone: options.alert ? undefined : (options.tone ?? 'danger'),
                  onPress: () => onAnswer(true),
                }
              : undefined
          }
          cancel={options?.alert ? null : undefined}
          accessory={
            option && <StackedActions options={options} option={option} onAnswer={onAnswer} />
          }
        >
          {options && (
            <p id={messageId} className="t-body text-secondary">
              {options.message}
            </p>
          )}
        </Sheet>
      ) : (
        <AnimatePresence onExitComplete={presentNext}>
          {shown?.open && <PointerAlert key="alert" options={shown.options} onAnswer={onAnswer} />}
        </AnimatePresence>
      )}
    </ConfirmContext>
  )
}
