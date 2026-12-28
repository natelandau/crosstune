const PAGES_AT_ONCE = 2

/**
 * Send pages in their order, two at a time, and give each answer as it comes. The answers can
 * come in another order. `onSettled` runs each time no page is left to read.
 *
 * @param send - Reads one page. It never rejects.
 * @returns `retry`, which reads one page again after the pages that still wait.
 */
export function readPages<Page, Outcome>(
  pages: readonly Page[],
  send: (page: Page) => Promise<Outcome>,
  onPage: (page: Page, outcome: Outcome) => void,
  onSettled: () => void,
): { retry: (page: Page) => void } {
  const waiting = [...pages]
  let running = 0
  const read = async (page: Page) => {
    const outcome = await send(page)
    running -= 1
    onPage(page, outcome)
    sendNext()
    if (running === 0) onSettled()
  }
  const sendNext = () => {
    for (const page of waiting.splice(0, PAGES_AT_ONCE - running)) {
      running += 1
      void read(page)
    }
  }
  sendNext()
  return {
    retry: (page) => {
      waiting.push(page)
      sendNext()
    },
  }
}
