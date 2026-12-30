/**
 * Have the browser ask before the page closes or reloads, until the returned function is called.
 * Call it only while there is something to lose: the listener keeps some browsers from storing the
 * page for a fast return with Back.
 */
export function askBeforeLeaving(target: Window = window): () => void {
  const onBeforeUnload = (event: BeforeUnloadEvent) => {
    event.preventDefault()
    // Legacy browsers only prompt when returnValue is set; empty keeps the browser's own text.
    event.returnValue = ''
  }
  target.addEventListener('beforeunload', onBeforeUnload)
  return () => target.removeEventListener('beforeunload', onBeforeUnload)
}
