import { vi } from 'vitest'

/** Reads the platform as a Mac's, so Cmd is the command key, or as anything else's, for Ctrl. */
export function onPlatform(platform: 'MacIntel' | 'Linux x86_64'): void {
  vi.spyOn(navigator, 'platform', 'get').mockReturnValue(platform)
}
