import { ArrowUpRight } from 'lucide-react'
import type { ReadAllowance } from '../../api/types'
import type { AIReadKind } from '../../db/types'
import { TAP_AREA } from '../../ui/tapArea'
import { PRIVACY_POLICY, PRIVACY_URL } from '../plan/planCopy'
import {
  freePlanReadsText,
  PHOTOS_KEPT_NOTE,
  READ_PHOTOS_QUESTION,
  READ_PHOTOS_REASON,
  READ_TEXT_QUESTION,
  READ_TEXT_REASON,
  TEXT_KEPT_NOTE,
  UNDER_18_NOTE,
} from './importCopy'

const TEXTS: Readonly<Record<AIReadKind, { question: string; reason: string; kept: string }>> = {
  photos: { question: READ_PHOTOS_QUESTION, reason: READ_PHOTOS_REASON, kept: PHOTOS_KEPT_NOTE },
  text: { question: READ_TEXT_QUESTION, reason: READ_TEXT_REASON, kept: TEXT_KEPT_NOTE },
}

/** Asks before anything is sent to be read by AI. The sheet's buttons take the answer. */
export function PermissionPage({
  kind,
  allowance,
}: {
  kind: AIReadKind
  allowance: ReadAllowance | null
}) {
  const { question, reason, kept } = TEXTS[kind]
  const limit = allowance?.limit
  return (
    <div className="t-body mx-auto flex max-w-prose flex-col gap-4 px-4 pt-6">
      <h3 className="t-heading text-center">{question}</h3>
      <p>{reason}</p>
      <p>{kept}</p>
      {/* Until the number is known, a hidden line keeps its place, so nothing moves as it comes. */}
      {(limit || !allowance) && (
        <p className={`font-semibold ${allowance ? '' : 'invisible'}`}>
          {freePlanReadsText(limit ?? 0)}
        </p>
      )}
      <p>{UNDER_18_NOTE}</p>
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
