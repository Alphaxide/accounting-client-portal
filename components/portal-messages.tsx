'use client'

import { useEffect, useRef, useState, type FormEvent } from 'react'
import { MessageSquare, Paperclip, Send } from 'lucide-react'
import { formatTime, portal, type Comment, type DocumentRecord, type Engagement, type RequestRecord, type Workspace } from '@/lib/portal'
import { Empty, Feedback, Field, Panel, field, primary, secondary } from './portal-ui'
import { RequestsView } from './portal-views'

type Conversation = { id: string; path: string; scope: string; client_name: string; firm_name: string; entity_name: string; entity_id: string; service_scope: string; unread?: number }
type Page = { items: Comment[]; has_more: boolean }

export function MessagesView({ workspace, engagements, engagementId, requests, documents, today, onRequest, onDocument, onAction }: {
  workspace: Workspace; engagementId?: string; engagements: Engagement[]; requests: RequestRecord[]; documents: DocumentRecord[]; today: string
  onRequest: (request: RequestRecord) => void; onDocument: (document: DocumentRecord, version?: string) => void; onAction: () => void
}) {
  const [mode, setMode] = useState<'messages' | 'requests'>('messages')
  const [conversations, setConversations] = useState<Conversation[] | null>(null)
  const [selected, setSelected] = useState('')
  const [error, setError] = useState('')
  const selectedConversation = conversations?.find((item) => item.id === selected)
  const root = 'workspaces/' + workspace.id
  useEffect(() => {
    const controller = new AbortController()
    const scopes = workspace.kind === 'client' ? [root] : engagements.filter((item) => item.can_review_documents && item.id === engagementId)
      .map((item) => root + '/engagements/' + item.id)
    Promise.all(scopes.map(async (scope) => {
      const path = scope + '/conversations'
      const items = await portal<Omit<Conversation, 'path' | 'scope'>[]>(path, { signal: controller.signal })
      return items.map((item) => ({ ...item, scope, path: path + '/' + item.id }))
    })).then((groups) => {
      const items = groups.flat()
      setConversations(items)
      setSelected((previous) => items.some((item) => item.id === previous) ? previous : items[0]?.id ?? '')
    }).catch((error: Error) => { if (!controller.signal.aborted) setError(error.message) })
    return () => controller.abort()
  }, [workspace.kind, root, engagements, engagementId])

  return <div className="space-y-5">
    <div className="flex flex-wrap gap-2"><button className={mode === 'messages' ? primary : secondary} onClick={() => setMode('messages')}>Conversations</button>
      <button className={mode === 'requests' ? primary : secondary} onClick={() => setMode('requests')}>Request replies</button></div>
    {mode === 'requests' ? <RequestsView onlyMessages requests={requests} today={today} onSelect={onRequest} /> : <>
      <Feedback>{error}</Feedback>
      <Panel title={workspace.kind === 'client' ? 'Messages with your accounting team' : 'Client messages'}
        action={conversations && conversations.length > 0 && <select aria-label="Conversation" className={field + ' max-w-[420px]'}
          value={selected} onChange={(event) => setSelected(event.target.value)}>
          {conversations.map((item) => <option key={item.id} value={item.id}>
            {workspace.kind === 'client' ? item.firm_name : item.client_name} · {item.entity_name} · {item.service_scope}{item.unread ? ' · ' + item.unread + ' unread' : ''}
          </option>)}
        </select>}>
        {selectedConversation && <Thread key={selectedConversation.path} path={selectedConversation.path} recipient={workspace.kind === 'client' ? selectedConversation.firm_name : selectedConversation.client_name}
          onDocument={onDocument} onAction={onAction} workspace={workspace.id} scopeId={selectedConversation.id}
          onRead={() => setConversations((value) => value?.map((item) => item.id === selectedConversation.id && item.unread ? { ...item, unread: 0 } : item) ?? null)}
          documents={documents.filter((doc) =>
            doc.scope === selectedConversation.scope && doc.entity_id === selectedConversation.entity_id)} />}
        {!conversations && !error && <Empty>Loading conversations…</Empty>}
        {conversations?.length === 0 && <Empty>No authorised accounting conversations are available.</Empty>}
      </Panel>
    </>}
  </div>
}

function Thread({ path, recipient, documents, onDocument, workspace, scopeId, onRead, onAction }: {
  path: string; recipient: string; documents: DocumentRecord[]; onDocument: (document: DocumentRecord, version?: string) => void
  workspace: string; scopeId: string; onRead: () => void; onAction: () => void
}) {
  const [messages, setMessages] = useState<Comment[] | null>(null)
  const [older, setOlder] = useState(false)
  const [message, setMessage] = useState('')
  const [attachment, setAttachment] = useState('')
  const [error, setError] = useState('')
  const [busy, setBusy] = useState(false)
  const id = useRef('')
  const actionRetry = useRef<{ signature: string; id: string } | null>(null)
  const [draftAction, setDraftAction] = useState('')
  const [refresh, setRefresh] = useState(0)
  const onReadRef = useRef(onRead)
  useEffect(() => { onReadRef.current = onRead }, [onRead])
  const offset = useRef(0)

  useEffect(() => {
    const controller = new AbortController()
    portal<Page>(path, { signal: controller.signal }).then(async (page) => {
      if (controller.signal.aborted) return
      setMessages(page.items)
      setOlder(page.has_more)
      offset.current = 0
      const lastMessage = page.items.at(-1)
      if (lastMessage) {
        await portal(path + '/read', { data: { last_message: lastMessage.id }, signal: controller.signal })
        if (!controller.signal.aborted) onReadRef.current()
      }
    })
      .catch((error: Error) => { if (!controller.signal.aborted) setError(error.message) })
    return () => controller.abort()
  }, [path, refresh])

  async function readEarlier() {
    setBusy(true); setError('')
    try {
      const nextOffset = offset.current + 50
      const page = await portal<Page>(path + '?page_offset=' + nextOffset)
      offset.current = nextOffset
      setMessages((current) => [...page.items.filter((item) => !current?.some((previous) => previous.id === item.id)), ...(current ?? [])])
      setOlder(page.has_more)
    } catch (error) {
      setError((error as Error).message)
    } finally {
      setBusy(false)
    }
  }

  async function send(event: FormEvent<HTMLFormElement>) {
    event.preventDefault()
    if (!message.trim() || busy) return
    setBusy(true); setError('')
    id.current ||= crypto.randomUUID()
    try {
      const attachedDocument = documents.find((item) => item.version_id === attachment)
      if (attachment && !attachedDocument) throw new Error('Select the attachment again.')
      await portal(path, { data: { message: message.trim(), message_id: id.current,
        attached_document: attachedDocument?.document_id ?? null, attached_version: attachedDocument?.version_id ?? null } })
      const page = await portal<Page>(path)
      setMessages(page.items)
      setOlder(page.has_more)
      offset.current = 0
      setMessage('')
      setAttachment('')
      id.current = ''
    } catch (error) {
      setError((error as Error).message)
    } finally {
      setBusy(false)
    }
  }

  async function assign(event: FormEvent<HTMLFormElement>, messageId: string) {
    event.preventDefault()
    setBusy(true)
    setError('')
    try {
      const input = { ...Object.fromEntries(new FormData(event.currentTarget)), scope_id: scopeId, message_id: messageId }
      const signature = JSON.stringify(input)
      if (actionRetry.current?.signature !== signature) actionRetry.current = { signature, id: crypto.randomUUID() }
      await portal('workspaces/' + workspace + '/delivery', {
        data: { operation: 'action_create', input: { ...input, id: actionRetry.current.id } },
      })
      actionRetry.current = null
      setDraftAction('')
      onAction()
    } catch (problem) {
      setError((problem as Error).message)
    } finally {
      setBusy(false)
    }
  }

  return <div className="space-y-4 p-5">
    <button className={secondary} disabled={busy} onClick={() => setRefresh((value) => value + 1)}>Refresh messages</button>
    {older && <button className={secondary} disabled={busy} onClick={() => void readEarlier()}>Load earlier messages</button>}
    {!messages && !error && <Empty>Loading messages…</Empty>}
    {messages?.length === 0 && <div className="flex items-center gap-2 text-xs text-[#777770]"><MessageSquare size={16} /> No messages yet.</div>}
    {messages?.map((item) => {
      const attached = item.attachment && documents.find((doc) => doc.document_id === item.attachment?.document_id)
      return <article key={item.id} className={'max-w-[85%] rounded-xl p-3 text-xs ' + (item.mine ? 'ml-auto bg-[#eaf6e7]' : 'bg-[#f3f7f1]')}>
      <p className="text-[11px] font-semibold text-[#356d2f]">{item.mine ? 'You' : item.author_name || (item.author_side === 'firm' ? 'Accounting team' : 'Client')}</p>
      <p className="mt-1 whitespace-pre-wrap break-words">{item.message}</p>
      {attached && <button className={secondary + ' mt-2 max-w-full'} onClick={() => onDocument(attached, item.attachment?.version_id)}>
        <Paperclip size={14} /><span className="truncate">{item.attachment?.filename ?? attached.filename}</span>
      </button>}
      <div className="mt-2 flex flex-wrap items-center gap-2">
        <p className="text-[10px] text-[#777770]">{formatTime(item.created_at)}</p>
        <button type="button" className="text-xs text-[#168708] underline" onClick={() => setDraftAction(draftAction === item.id ? '' : item.id)}>Assign action</button>
      </div>
      {draftAction === item.id && <form className="mt-3 space-y-2" onSubmit={(event) => void assign(event, item.id)}>
        <Field name="title" label="Action" maxLength={140} required />
        <Field name="assignee" label="Assignee email" type="email" required />
        <Field name="due_on" label="Due date" type="date" required />
        <button className={secondary} disabled={busy}>Assign</button>
      </form>}
    </article>
    })}
    <form className="space-y-2 border-t border-[#eeeeea] pt-3" onSubmit={send}><p className="text-xs font-medium">To {recipient}</p>
      {documents.length > 0 && <label className="flex items-center gap-2 text-xs font-medium">
        <Paperclip size={15} /><span className="shrink-0">Attach a document</span>
        <select value={attachment} className={field} disabled={busy}
          onChange={(event) => { setAttachment(event.target.value); id.current = '' }}>
          <option value="">No attachment</option>
          {documents.map((doc) => <option key={doc.document_id} value={doc.version_id}>{doc.filename} · v{doc.version_number}</option>)}
        </select>
      </label>}
      <div className="flex items-end gap-2"><textarea aria-label="Write a message" placeholder="Write a message…" rows={2} className={field} value={message} maxLength={2000} required
        disabled={busy} onChange={(event) => { setMessage(event.target.value); id.current = '' }} />
      <button className={primary} aria-label="Send message" disabled={busy || !message.trim()}><Send size={16} /></button></div>
    </form>
    <Feedback>{error}</Feedback>
  </div>
}
