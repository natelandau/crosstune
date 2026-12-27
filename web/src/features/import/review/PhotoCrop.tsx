import { useContext } from 'react'
import type { FoundTune } from '../foundTune'
import { PhotoCropContext } from './PhotoCropContext'

/** The part of the photo that a tune was read from. Nothing for a tune that is on no photo. */
export function PhotoCrop({ page, position }: Pick<FoundTune, 'page' | 'position'>) {
  const draw = useContext(PhotoCropContext)
  return draw && page !== null && position ? draw(page, position) : null
}
