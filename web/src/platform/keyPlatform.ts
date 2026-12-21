/** Which modifier the platform's shortcuts use: Cmd on Apple platforms, Ctrl elsewhere. */
export type KeyPlatform = 'mac' | 'other'

export const keyPlatform = (nav: Pick<Navigator, 'platform'> = navigator): KeyPlatform =>
  /Mac|iPhone|iPad|iPod/.test(nav.platform) ? 'mac' : 'other'

/** Whether a press is a Mac's Control-click, which opens the context menu. */
export const isMacControlPress = (event: { ctrlKey: boolean }): boolean =>
  event.ctrlKey && keyPlatform() === 'mac'

/** Whether an event holds the platform's command key: Cmd on Apple platforms, Ctrl elsewhere. */
export const isCommandHeld = (
  event: { metaKey: boolean; ctrlKey: boolean },
  platform: KeyPlatform = keyPlatform(),
): boolean =>
  platform === 'mac' ? event.metaKey && !event.ctrlKey : event.ctrlKey && !event.metaKey
