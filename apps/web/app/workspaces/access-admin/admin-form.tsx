'use client'

import { useActionState, useState } from 'react'
import { changeAccess, type AdminOperation } from './actions'

export type Option = { value: string; label: string; matches?: string }
export type Field = {
  name: string
  label: string
  type?: 'email' | 'date' | 'checkbox'
  optional?: boolean
  options?: Option[]
  dependsOn?: string
  maxLength?: number
}

export function AdminForm({ operation, button, fields = [], fixed = {} }: {
  operation: AdminOperation
  button: string
  fields?: Field[]
  fixed?: Record<string, string>
}) {
  const [values, setValues] = useState<Record<string, string>>({})
  const [status, submit, pending] = useActionState(async (_state: { ok: boolean; message: string }, form: FormData) => {
    const result = await changeAccess(operation, fixed, form)
    if (result.ok) setValues({})
    return result
  }, { ok: false, message: '' })

  function change(name: string, value: string) {
    setValues(current => {
      const next = { ...current, [name]: value }
      for (const field of fields) {
        if (field.dependsOn === name) next[field.name] = ''
      }
      return next
    })
  }

  return (
    <form action={submit} className="text-sm">
      <fieldset className="space-y-2" disabled={pending}>
        {fields.map(({ name, label, type, optional, options, dependsOn, maxLength }) => {
          const fieldClasses = 'w-full rounded-lg border bg-background px-2 py-1.5'
          const value = values[name] ?? ''
          if (type === 'checkbox') return (
            <label key={name} className="flex items-center gap-2">
              <input name={name} type="checkbox" checked={value === 'on'}
                onChange={event => change(name, event.target.checked ? 'on' : '')} />
              {label}
            </label>
          )
          const choices = options?.filter(option => !dependsOn || option.matches === values[dependsOn])
          return (
            <label key={name} className="grid gap-1">
              {label}
              {choices ? (
                <select className={fieldClasses} name={name} value={value} required={!optional}
                  onChange={event => change(name, event.target.value)}>
                  <option value="">{optional ? 'All sites' : 'Choose an option'}</option>
                  {choices.map(option => <option key={option.value} value={option.value}>{option.label}</option>)}
                </select>
              ) : (
                <input className={fieldClasses} name={name} type={type ?? 'text'} value={value} required={!optional}
                  maxLength={maxLength ?? 255} onChange={event => change(name, event.target.value)} />
              )}
            </label>
          )
        })}
        <button type="submit" className="rounded-lg border bg-card px-3 py-1.5 font-medium">
          {pending ? 'Saving…' : button}
        </button>
        {status.message && <p role="status">{status.message}</p>}
      </fieldset>
    </form>
  )
}
