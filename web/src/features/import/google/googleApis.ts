/** Google Identity Services, which opens the window where a person signs in and gives access. */
export const GOOGLE_SIGN_IN_SCRIPT_URL = 'https://accounts.google.com/gsi/client'
/** Google's loader, which loads the Picker. */
export const GOOGLE_PICKER_SCRIPT_URL = 'https://apis.google.com/js/api.js'

/** How long the scripts get before the load gives up. */
const LOAD_TIMEOUT_MS = 15_000

export interface TokenAnswer {
  access_token?: string
  /** The permissions that the person gave, with a space between them. */
  scope?: string
  error?: string
}

export interface TokenClientConfig {
  client_id: string
  scope: string
  include_granted_scopes: boolean
  callback: (answer: TokenAnswer) => void
  /** For a window that did not open, or that closed with no answer. */
  error_callback: (error: { type: string }) => void
}

export interface PickerAnswer {
  action: string
  docs?: { id: string }[]
}

interface PickerView {
  setMode(mode: string): PickerView
}

interface Picker {
  setVisible(isVisible: boolean): void
  dispose(): void
}

interface PickerBuilder {
  addView(view: PickerView): PickerBuilder
  setAppId(projectNumber: string): PickerBuilder
  setDeveloperKey(key: string): PickerBuilder
  setOAuthToken(token: string): PickerBuilder
  setCallback(callback: (answer: PickerAnswer) => void): PickerBuilder
  build(): Picker
}

interface PickerApi {
  Action: { PICKED: string; CANCEL: string; ERROR: string }
  ViewId: { SPREADSHEETS: string }
  DocsViewMode: { LIST: string }
  DocsView: new (viewId: string) => PickerView
  PickerBuilder: new () => PickerBuilder
}

/** The part of Google's scripts that the import uses, so no type package is needed. */
export interface Google {
  accounts: {
    oauth2: {
      initTokenClient(config: TokenClientConfig): { requestAccessToken(): void }
      hasGrantedAllScopes(answer: TokenAnswer, scope: string): boolean
    }
  }
  picker: PickerApi
}

export interface PickerLoadOptions {
  callback: () => void
  onerror: () => void
  timeout: number
  ontimeout: () => void
}

export interface GoogleApis {
  /** The `google` global. */
  google: Google
  /** The `gapi` global. */
  gapi: { load(name: 'picker', options: PickerLoadOptions): void }
}

declare global {
  interface Window {
    google?: Google
    gapi?: GoogleApis['gapi']
  }
}

const loadingScripts = new Map<string, Promise<void>>()

function loadScript(url: string): Promise<void> {
  // A try after the other script failed waits for this one, and never adds it again.
  const underWay = loadingScripts.get(url)
  if (underWay) return underWay
  const script = addScript(url).finally(() => loadingScripts.delete(url))
  loadingScripts.set(url, script)
  return script
}

function addScript(url: string): Promise<void> {
  return new Promise((resolve, reject) => {
    const script = document.createElement('script')
    const fail = (reason: string) => {
      clearTimeout(timer)
      script.remove()
      reject(new Error(`Expected ${url} to load, got ${reason}`))
    }
    const timer = setTimeout(() => fail('no answer in time'), LOAD_TIMEOUT_MS)
    script.src = url
    script.async = true
    script.addEventListener('load', () => {
      clearTimeout(timer)
      resolve()
    })
    script.addEventListener('error', () => fail('a failed request'))
    document.head.append(script)
  })
}

function loadPicker(gapi: GoogleApis['gapi']): Promise<void> {
  return new Promise((resolve, reject) => {
    const fail = () => reject(new Error("Expected Google's Picker to load, got no Picker"))
    gapi.load('picker', {
      callback: resolve,
      onerror: fail,
      timeout: LOAD_TIMEOUT_MS,
      ontimeout: fail,
    })
  })
}

async function load(): Promise<Google> {
  await Promise.all([
    window.google?.accounts ? undefined : loadScript(GOOGLE_SIGN_IN_SCRIPT_URL),
    window.gapi ? undefined : loadScript(GOOGLE_PICKER_SCRIPT_URL),
  ])
  const { gapi } = window
  if (gapi && !window.google?.picker) await loadPicker(gapi)
  const { google } = window
  if (!google?.accounts || !google.picker) {
    throw new Error("Expected Google's sign-in and Picker, got scripts without them")
  }
  return google
}

let loading: Promise<Google> | null = null

/**
 * Load Google's sign-in and Picker, once. A failed load can be tried again.
 *
 * @throws Error when a script does not load.
 */
export function loadGoogleApis(): Promise<Google> {
  loading ??= load().finally(() => {
    loading = null
  })
  return loading
}
