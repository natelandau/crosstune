/** Dims a control and ignores presses on it while it cannot be used, such as during a recording. */
export const unusableWhen = (unusable: boolean | undefined) =>
  unusable ? 'pointer-events-none opacity-50' : ''
