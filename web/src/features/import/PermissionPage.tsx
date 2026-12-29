import {
  ArrowUpRight,
  ClipboardList,
  Clock,
  Image,
  Lock,
  Ticket,
  Users,
  type LucideIcon,
} from 'lucide-react'
import type { ReadAllowance } from '../../api/types'
import type { AIReadKind } from '../../db/types'
import { FeatureIcon } from '../../ui/FeatureIcon'
import { ROW_BOX } from '../../ui/RowList'
import { TAP_AREA } from '../../ui/tapArea'
import { PRIVACY_POLICY, PRIVACY_URL } from '../plan/planCopy'
import {
  freePlanReadsText,
  PHOTOS_DELETED_NOTE,
  PHOTOS_KEPT_NOTE,
  READ_PHOTOS_QUESTION,
  READ_PHOTOS_REASON,
  READ_TEXT_QUESTION,
  READ_TEXT_REASON,
  TEXT_DELETED_NOTE,
  TEXT_KEPT_NOTE,
  UNDER_18_NOTE,
} from './importCopy'

interface PermissionTexts {
  icon: LucideIcon
  question: string
  reason: string
  /** What Crosstune sends and keeps. */
  kept: string
  /** When Anthropic deletes what it was sent. */
  deleted: string
}

const TEXTS: Readonly<Record<AIReadKind, PermissionTexts>> = {
  photos: {
    icon: Image,
    question: READ_PHOTOS_QUESTION,
    reason: READ_PHOTOS_REASON,
    kept: PHOTOS_KEPT_NOTE,
    deleted: PHOTOS_DELETED_NOTE,
  },
  text: {
    icon: ClipboardList,
    question: READ_TEXT_QUESTION,
    reason: READ_TEXT_REASON,
    kept: TEXT_KEPT_NOTE,
    deleted: TEXT_DELETED_NOTE,
  },
}

function FactRow({
  icon: Icon,
  text,
  isHidden = false,
}: {
  icon: LucideIcon
  text: string
  /** Keeps the row's place with nothing in it. */
  isHidden?: boolean
}) {
  return (
    <li className={`flex items-center gap-3 px-4 py-2.5 ${isHidden ? 'invisible' : ''}`}>
      <Icon className="text-secondary size-4.5 shrink-0" aria-hidden />
      <span className="min-w-0">{text}</span>
    </li>
  )
}

/**
 * Asks before anything is sent to be read by AI. The sheet's buttons take the answer. Show it in
 * a sheet with `fillsHeight`, which it reads to leave out its large icon where the room is short.
 */
export function PermissionPage({
  kind,
  allowance,
}: {
  kind: AIReadKind
  allowance: ReadAllowance | null
}) {
  const { icon, question, reason, kept, deleted } = TEXTS[kind]
  const limit = allowance?.limit
  return (
    <div className="t-body max-w-permission mx-auto my-auto flex w-full flex-col gap-3">
      {/* In rem, so the room it asks for grows with the text. Narrow text takes more lines. */}
      <div className="mb-1 [@container_(height<27rem)]:hidden [@container_(width<30rem)_and_(height<36rem)]:hidden">
        <FeatureIcon icon={icon} size="extra-large" />
      </div>
      <h3 className="t-screen-title">{question}</h3>
      <p className="t-heading leading-snug font-normal text-pretty">{reason}</p>
      <ul className={`${ROW_BOX} bg-surface my-1`}>
        <FactRow icon={Lock} text={kept} />
        <FactRow icon={Clock} text={deleted} />
        {/* Until the number is known, a hidden row keeps its place, so nothing moves as it comes. */}
        {(limit || !allowance) && (
          <FactRow icon={Ticket} text={freePlanReadsText(limit ?? 0)} isHidden={!allowance} />
        )}
        <FactRow icon={Users} text={UNDER_18_NOTE} />
      </ul>
      <p>
        <a
          href={PRIVACY_URL}
          target="_blank"
          rel="noopener noreferrer"
          className={`text-accent inline-flex items-center gap-1 ${TAP_AREA}`}
        >
          {PRIVACY_POLICY}
          <ArrowUpRight className="size-4 shrink-0" aria-hidden />
        </a>
      </p>
    </div>
  )
}
