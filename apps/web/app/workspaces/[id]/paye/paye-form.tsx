'use client'

import { useActionState, useState } from 'react'

export type PayeField = {
  name: string
  label: string
  type?: 'date' | 'month' | 'decimal' | 'textarea' | 'checkbox'
  options?: { value: string; label: string }[]
  initial?: string
}

const inputClass = 'rounded-lg border bg-background px-3 py-2'

export function PayeForm({ action, button, fields = [] }: {
  action: (previous: string, form: FormData) => Promise<string>
  button: string
  fields?: PayeField[]
}) {
  const [message, submit, pending] = useActionState(action, '')
  const [values, setValues] = useState<Record<string, string>>({})
  const setValue = (name: string, value: string) => setValues(current => ({ ...current, [name]: value }))

  return (
    <form action={submit} className="text-sm">
      <fieldset className="space-y-2" disabled={pending}>
        {fields.map(({ name, label, type, options, initial }) => {
          const value = values[name] ?? initial ?? ''
          if (type === 'checkbox') {
            return (
              <label key={name} className="flex items-start gap-2">
                <input className="mt-1" type="checkbox" name={name} required checked={value === 'on'}
                  onChange={event => setValue(name, event.target.checked ? 'on' : '')} />
                {label}
              </label>
            )
          }
          return (
            <label key={name} className="grid gap-1">
              {label}
              {options ? (
                <select className={inputClass} name={name} required value={value}
                  onChange={event => setValue(name, event.target.value)}>
                  <option value="">Choose an option</option>
                  {options.map(option => <option key={option.value} value={option.value}>{option.label}</option>)}
                </select>
              ) : type === 'textarea' ? (
                <textarea className={inputClass} name={name} value={value} rows={3} required maxLength={2000}
                  onChange={event => setValue(name, event.target.value)} />
              ) : (
                <input className={inputClass} name={name} type={type === 'decimal' ? 'text' : type || 'text'} value={value}
                  inputMode={type === 'decimal' ? 'decimal' : undefined} required maxLength={255}
                  onChange={event => setValue(name, event.target.value)} />
              )}
            </label>
          )
        })}
        <button type="submit" className="rounded-lg border bg-card px-3 py-2 font-medium">
          {pending ? 'Saving…' : button}
        </button>
        {message && <p role="status">{message}</p>}
      </fieldset>
    </form>
  )
}
