'use client'

import { useActionState, useState } from 'react'

export function RequestForm({ action, button, label, entities }: {
  action: (form: FormData) => Promise<string>
  button: string
  label?: string
  entities?: { id: string; name: string }[]
}) {
  const [text, setText] = useState('')
  const [error, submit, pending] = useActionState(async (_previous: string, form: FormData) => {
    const result = await action(form)
    if (!result) setText('')
    return result
  }, '')

  return (
    <form action={submit}>
      <fieldset disabled={pending} className="space-y-2">
        {entities && (
          <label className="grid gap-1 text-sm">
            Legal entity
            <select className="rounded-lg border bg-background px-3 py-2" name="entity_id" required defaultValue="">
              <option value="" disabled>Choose a legal entity</option>
              {entities.map(({ id, name }) => <option value={id} key={id}>{name}</option>)}
            </select>
          </label>
        )}
        {label && (
          <label className="grid gap-1 text-sm">
            {label}
            <textarea name="text" rows={2} required maxLength={2000} value={text}
              onChange={(event) => setText(event.target.value)} className="rounded-lg border bg-background px-3 py-2" />
          </label>
        )}
        {entities && (
          <label className="grid gap-1 text-sm">
            Due date (optional)
            <input name="due_on" type="date" min="1900-01-01" max="9999-12-31"
              className="w-fit rounded-lg border bg-background px-3 py-2" />
          </label>
        )}
        <button className="rounded-lg border px-3 py-2 text-sm" type="submit">
          {pending ? 'Saving…' : button}
        </button>
        {error && <p role="alert" className="text-sm text-destructive">{error}</p>}
      </fieldset>
    </form>
  )
}
