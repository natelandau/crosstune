import { createContext, type ReactNode } from 'react'
import type { PagePosition } from '../../../api/types'

/** Draws the part of a photo page that a tune was read from. */
type DrawPhotoCrop = (page: number, position: PagePosition) => ReactNode

/** What draws the crops, or null for a source with no photos. */
export const PhotoCropContext = createContext<DrawPhotoCrop | null>(null)
