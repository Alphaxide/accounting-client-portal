import { useEffect, useRef, type ComponentProps, type ReactNode } from 'react'
import { X, type LucideIcon } from 'lucide-react'

export const panel = 'rounded-xl border border-[#e5e5df] bg-white'
export const field = 'mt-1.5 min-h-10 w-full rounded-lg border border-[#e2e2dc] bg-white px-3 py-2 text-xs outline-none focus:border-[#8bcf7e]'
export const primary = 'inline-flex items-center justify-center gap-2 rounded-lg bg-[#14a800] px-4 py-2.5 text-xs font-semibold text-white disabled:opacity-50'
export const secondary = 'inline-flex items-center justify-center gap-2 rounded-lg border border-[#deded8] bg-white px-3 py-2.5 text-xs font-semibold text-[#5d5d57] hover:bg-[#fafaf8] disabled:opacity-50'

export function Panel({ title, detail, action, children }: { title: string; detail?: string; action?: ReactNode; children: ReactNode }) {
  return <section className={panel}>
    <div className="flex flex-wrap items-center justify-between gap-3 border-b border-[#eeeeea] px-5 py-4">
      <div><h2 className="text-sm font-semibold">{title}</h2>{detail && <p className="mt-1 text-xs text-[#85857d]">{detail}</p>}</div>
      {action}
    </div>
    {children}
  </section>
}

export function Stat({ label, value, icon: Icon }: { label: string; value: string | number; icon: LucideIcon }) {
  return <div className={panel + ' p-4'}><div className="flex items-center justify-between gap-2 text-xs text-[#777770]">
    <span>{label}</span><Icon className="text-[#8aa584]" size={16} />
  </div><p className="mt-3 text-2xl font-semibold tracking-tight">{value}</p></div>
}

export function Status({ label }: { label: string }) {
  const tone = /approved|complete|connected/i.test(label) ? 'bg-[#e8f5e5] text-[#27821e]'
    : /pending|progress|today|scanning/i.test(label) ? 'bg-[#fff5db] text-[#9a6f00]'
    : /rejected|overdue|blocked|unavailable/i.test(label) ? 'bg-[#fff0ed] text-[#a84637]' : 'bg-[#f1f1ed] text-[#777770]'
  return <span className={'inline-flex whitespace-nowrap rounded-full px-2 py-1 text-[10px] font-semibold ' + tone}>{label}</span>
}

export function Empty({ children }: { children: ReactNode }) {
  return <p className="px-5 py-10 text-center text-xs text-[#777770]">{children}</p>
}

export function Feedback({ children }: { children: ReactNode }) {
  if (!children) return null
  return <p role="alert" className="rounded-lg border border-[#f4d4cb] bg-[#fff3ef] px-3 py-2 text-xs text-[#9f382a]">{children}</p>
}

export function Field({ label, ...props }: ComponentProps<'input'> & { label: string }) {
  return <label className="block text-xs font-medium">{label}<input {...props} className={field} /></label>
}

export function Surface({ title, eyebrow, onClose, drawer = false, children }: {
  title: string; eyebrow: string; onClose: () => void; drawer?: boolean; children: ReactNode
}) {
  const dialog = useRef<HTMLDialogElement>(null)
  useEffect(() => {
    const element = dialog.current
    element?.showModal()
    return () => element?.close()
  }, [])
  return <dialog ref={dialog} aria-label={title} onCancel={(event) => { event.preventDefault(); onClose() }}
    onClick={(event) => { if (event.target === event.currentTarget) onClose() }}
    className={drawer
      ? 'fixed inset-y-0 right-0 left-auto m-0 h-full max-h-full w-full max-w-[480px] overflow-y-auto bg-white p-0 shadow-2xl backdrop:bg-black/25'
      : 'm-auto max-h-[90vh] w-[calc(100%-2rem)] max-w-[520px] overflow-y-auto rounded-xl border border-[#e2e2dc] bg-white p-0 shadow-2xl backdrop:bg-black/25'}>
    <div className={drawer ? 'min-h-full' : ''}>
      <div className="flex items-start justify-between gap-3 border-b border-[#eeeeea] px-6 py-5">
        <div className="min-w-0"><p className="text-[10px] font-semibold uppercase tracking-wider text-[#14a800]">{eyebrow}</p>
          <h2 className="mt-1 break-words text-base font-semibold">{title}</h2></div>
        <button type="button" onClick={onClose} className="rounded-md p-1.5 text-[#777770] hover:bg-[#f5f5f1]" aria-label="Close"><X size={18} /></button>
      </div>
      <div className="space-y-4 p-6">{children}</div>
    </div>
  </dialog>
}
