// What both pages share: the way to the host, and making elements without HTML from data.

type Api = { postMessage(m: unknown): void; getState(): unknown; setState(s: unknown): void }
declare const acquireVsCodeApi: () => Api
export const api = acquireVsCodeApi()

export type Child = Node | string | null | undefined | false | Child[]
type Props = { class?: string; title?: string; key?: string; color?: string; onClick?: (e: MouseEvent) => void; [attr: `aria-${string}`]: string | undefined; role?: string; id?: string; disabled?: boolean; tabindex?: string }

/** An element; text is always set as text. `key` is what finds it again after it has been built anew. */
export const h = <K extends keyof HTMLElementTagNameMap>(tag: K, props: Props = {}, ...children: Child[]): HTMLElementTagNameMap[K] => {
  const el = document.createElement(tag)
  for (const [name, value] of Object.entries(props)) {
    if (value === undefined || value === false) continue
    if (name === 'onClick') el.addEventListener('click', value as unknown as EventListener)
    else if (name === 'color') el.style.color = String(value)
    else if (name === 'key') el.dataset.key = String(value)
    else el.setAttribute(name, value === true ? '' : String(value))
  }
  const add = (c: Child): void => {
    if (Array.isArray(c)) c.forEach(add)
    else if (c) el.append(c)
  }
  add(children)
  return el
}

export const button = (key: string, label: string, onClick: (e: MouseEvent) => void, props: Props = {}) => {
  const b = h('button', { key, onClick, ...props }, label)
  b.type = 'button'
  return b
}

/** Puts new content in a place, keeping the keyboard where it was, and what was typed in a field with it. */
export const refill = (place: HTMLElement, ...children: Child[]) => {
  const held = document.activeElement instanceof HTMLElement && place.contains(document.activeElement) ? document.activeElement : null
  const key = held?.dataset.key
  const range = held instanceof HTMLInputElement ? [held.selectionStart, held.selectionEnd] as const : null
  place.replaceChildren()
  const add = (c: Child): void => {
    if (Array.isArray(c)) c.forEach(add)
    else if (c) place.append(c)
  }
  add(children)
  if (!key) return
  const again = place.querySelector<HTMLElement>(`[data-key="${CSS.escape(key)}"]`)
  again?.focus({ preventScroll: true })
  if (range && again instanceof HTMLInputElement) again.setSelectionRange(range[0], range[1])
}

export const onMessage = <M extends { type: string }>(hear: (m: M) => void) =>
  window.addEventListener('message', e => {
    const m = e.data as M | null
    if (m && typeof m === 'object' && typeof m.type === 'string') hear(m)
  })
