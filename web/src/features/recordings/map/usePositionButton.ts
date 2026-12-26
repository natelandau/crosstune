import { useEffect, useRef, useState } from 'react'
import { useLocationPermission } from '../../../platform/locationPermission'
import { heldDevicePoint, type DevicePoint } from '../../../ui/mapRegionSession'
import { useLatest } from '../../../ui/useLatest'
import { devicePosition } from '../../capture/devicePosition'
import { NO_CURRENT_LOCATION } from '../../recording/location/locationEditorCopy'
import { MAP_LOCATION_ACCESS_OFF } from '../recordingsCopy'

/** The code of `GeolocationPositionError.PERMISSION_DENIED`. */
const PERMISSION_DENIED = 1

export interface PositionButton {
  /** Whether the note that comes before the browser's question shows. */
  showsNote: boolean
  isAsking: boolean
  /** Why the last press found no position, or null. */
  message: string | null
  /** Returns the request for the position when it asks at once, with no note. */
  press: () => Promise<void> | undefined
  /** Asks for the position from the note, once however often it is pressed. */
  proceed: () => void
  /** Takes the note or the message away, once the musician does something else on the map. */
  dismiss: () => void
}

/**
 * The map's position button. The browser is asked only from a press, and only after the note while
 * it can still raise its question.
 */
export function usePositionButton(onPosition: (point: DevicePoint) => void): PositionButton {
  const permission = useLocationPermission()
  const [shown, setShown] = useState<'note' | 'failure' | 'refusal' | 'waiting' | null>(null)
  const [isAsking, setIsAsking] = useState(false)
  const isAskingRef = useRef(false)
  // A message tells of the permission it was found under, and one that has since changed can be
  // wrong. Only a denial keeps it, since that can arrive just after the request it made fail.
  const [readPermission, setReadPermission] = useState(permission)
  if (permission !== readPermission) {
    setReadPermission(permission)
    if (permission !== 'denied' && (shown === 'failure' || shown === 'refusal')) setShown(null)
  }
  const onPositionRef = useLatest(onPosition)
  // A position that arrives after sign-out must reach no one.
  const isMounted = useRef(false)
  useEffect(() => {
    isMounted.current = true
    return () => {
      isMounted.current = false
    }
  }, [])

  const ask = async () => {
    if (isAskingRef.current) return
    isAskingRef.current = true
    setIsAsking(true)
    let isRefused = false
    const position = await devicePosition(navigator.geolocation, ({ code }) => {
      isRefused = code === PERMISSION_DENIED
    })
    isAskingRef.current = false
    if (!isMounted.current) return
    setIsAsking(false)
    if (position) setShown(null)
    else setShown(isRefused ? 'refusal' : 'failure')
    if (position) onPositionRef.current({ lat: position.lat, lon: position.lon })
  }

  const press = () => {
    if (isAskingRef.current) return
    if (permission === null) {
      setShown('waiting')
      return
    }
    if (permission === 'denied') {
      setShown('failure')
      return
    }
    // Some browsers never say that they allow it, but a position they gave shows that they do.
    if (permission === 'granted' || heldDevicePoint()) {
      setShown(null)
      return ask()
    }
    setShown(shown === 'note' ? null : 'note')
  }

  // A press before the browser has said what it allows acts once, when the answer arrives.
  const pressRef = useLatest(press)
  useEffect(() => {
    if (permission !== null && shown === 'waiting') void pressRef.current()
  }, [permission, shown, pressRef])

  const failure = () => {
    if (shown !== 'failure' && shown !== 'refusal') return null
    if (permission === 'denied') return MAP_LOCATION_ACCESS_OFF
    // The musician closed the browser's question without an answer, so nothing is wrong.
    return permission === 'prompt' && shown === 'refusal' ? null : NO_CURRENT_LOCATION
  }

  return {
    showsNote: shown === 'note',
    isAsking,
    message: failure(),
    press,
    proceed: () => void ask(),
    dismiss: () => setShown(null),
  }
}
