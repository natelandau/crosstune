import { onTestFinished } from 'vitest'

/** Where the device is, or null for a request that fails. */
type Answer = { lat: number; lon: number } | null

/**
 * Fakes `navigator.geolocation` for one test. It gives `answer` to each request at once, or
 * without one holds them until the test answers.
 */
export function fakeGeolocationForTest(answer?: Answer) {
  const held: { found: PositionCallback; failed?: PositionErrorCallback | null }[] = []
  let requests = 0
  const settle = (to: Answer, code = 2) => {
    for (const { found, failed } of held.splice(0)) {
      if (!to) failed?.({ code } as GeolocationPositionError)
      else {
        const coords = { latitude: to.lat, longitude: to.lon, accuracy: 12 }
        found({ coords } as GeolocationPosition)
      }
    }
  }
  const descriptor = Object.getOwnPropertyDescriptor(navigator, 'geolocation')
  Object.defineProperty(navigator, 'geolocation', {
    configurable: true,
    value: {
      getCurrentPosition: (found: PositionCallback, failed?: PositionErrorCallback | null) => {
        requests += 1
        held.push({ found, failed })
        if (answer !== undefined) settle(answer)
      },
    },
  })
  onTestFinished(() => {
    if (descriptor) Object.defineProperty(navigator, 'geolocation', descriptor)
    else Reflect.deleteProperty(navigator, 'geolocation')
  })
  return {
    /** How many times the position was asked for. */
    requests: () => requests,
    find: (lat: number, lon: number) => settle({ lat, lon }),
    /** Fails with an error code, 2 for no position found and 1 for a denial. */
    fail: (code?: 1 | 2) => settle(null, code),
    /** Changes what the next requests get. */
    answerWith: (next: Answer) => {
      answer = next
    },
  }
}
