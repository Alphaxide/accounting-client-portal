'use client'

import { useEffect, useRef, useState, type FormEvent } from 'react'
import { Bell, MessageSquare, Paperclip, Send, Users } from 'lucide-react'
import { formatTime, portal, PortalError, roleNames, type Comment, type DocumentRecord, type RequestRecord, type Workspace } from '@/lib/portal'
import { Empty, Feedback, Panel, Stat, field, primary, secondary } from './portal-ui'
import { RequestsView } from './portal-views'

type Participant = { id: string; side: 'client' | 'firm'; name: string | null; mine: boolean }
type Conversation = {
  id: string; client_name: string; firm_name: string; entity_name: string; entity_id: string;
  site_name?: string | null; service_scope: string; unread?: number; participants?: Participant[]
}
type Page = { items: Comment[]; has_more: boolean }

export function MessagesView({ workspace, engagementId, requests, documents, today, onRequest, onDocument }: {
  workspace: Workspace; engagementId?: string; requests: RequestRecord[]; documents: DocumentRecord[]; today: string
  onRequest: (request: RequestRecord) => void; onDocument: (document: DocumentRecord, version?: string) => void
}) {
  const [mode, setMode] = useState<'messages' | 'requests'>('messages')
  const [conversations, setConversations] = useState<Conversation[] | null>(null)
  const [selected, setSelected] = useState('')
  const [error, setError] = useState('')
  const selectedConversation = conversations?.find((item) => item.id === selected)
  const root = 'workspaces/' + workspace.id
  const scope = workspace.kind === 'client' ? root : engagementId ? root + '/engagements/' + engagementId : ''
  useEffect(() => {
    if (!scope || mode !== 'messages') return
    const controller = new AbortController()
    let timer: number
    async function refresh() {
      try {
        if (document.hidden) return
        const items = await portal<Conversation[]>(scope + '/conversations', { signal: controller.signal })
        if (controller.signal.aborted) return
        setConversations(items)
        setSelected((previous) => items.some((item) => item.id === previous) ? previous : items[0]?.id ?? '')
        setError('')
      } catch (error) {
        if (controller.signal.aborted) return
        if (error instanceof PortalError && [401, 403, 404].includes(error.status)) setConversations([])
        setError((error as Error).message)
      } finally {
        if (!controller.signal.aborted) timer = window.setTimeout(refresh, 15_000)
      }
    }
    void refresh()
    return () => { controller.abort(); window.clearTimeout(timer) }
  }, [mode, scope])

  return <div className="space-y-5">
    {workspace.kind === 'firm' && conversations && <section aria-label="Messages in this scope" className="grid grid-cols-2 gap-3 sm:grid-cols-3">
      <Stat label="Conversations" value={conversations.length} icon={MessageSquare} />
      <Stat label="Conversations with unread messages" value={conversations.filter((item) => (item.unread ?? 0) > 0).length} icon={Bell} />
      <Stat label="Requests with replies" value={requests.filter((request) => request.comments.length).length} icon={Users} />
    </section>}
    <div className="flex flex-wrap gap-2"><button className={mode === 'messages' ? primary : secondary} onClick={() => setMode('messages')}>Group chats</button>
      <button className={mode === 'requests' ? primary : secondary} onClick={() => setMode('requests')}>Request replies</button></div>
    {mode === 'requests' ? <RequestsView onlyMessages requests={requests} today={today} onSelect={onRequest} /> : <>
      <Feedback>{error}</Feedback>
      <Panel title="Engagement group chat"
        action={conversations && conversations.length > 0 && <select aria-label="Group chat" className={field + ' max-w-[420px]'}
          value={selected} onChange={(event) => setSelected(event.target.value)}>
          {conversations.map((item) => <option key={item.id} value={item.id}>
            {[workspace.kind === 'client' ? item.firm_name : item.client_name, item.entity_name, item.site_name, item.service_scope,
              item.unread ? item.unread + ' unread' : null].filter(Boolean).join(' · ')}
          </option>)}
        </select>}>
        {selectedConversation && <Thread key={selectedConversation.id} path={scope + '/conversations/' + selectedConversation.id}
          conversation={selectedConversation} onDocument={onDocument}
          onRead={() => setConversations((value) => value?.map((item) => item.id === selectedConversation.id && item.unread ? { ...item, unread: 0 } : item) ?? null)}
          documents={documents.filter((doc) =>
            doc.scope === scope && doc.entity_id === selectedConversation.entity_id)} />}
        {!conversations && !error && <Empty>Loading group chats…</Empty>}
        {conversations?.length === 0 && <Empty>No engagement group chats are available.</Empty>}
      </Panel>
    </>}
  </div>
}

function Thread({ path, conversation, documents, onDocument, onRead }: {
  path: string; conversation: Conversation; documents: DocumentRecord[]; onDocument: (document: DocumentRecord, version?: string) => void
  onRead: () => void
}) {
  const [messages, setMessages] = useState<Comment[] | null>(null)
  const [older, setOlder] = useState(false)
  const [message, setMessage] = useState('')
  const [attachment, setAttachment] = useState('')
  const [error, setError] = useState('')
  const [loadError, setLoadError] = useState('')
  const [busy, setBusy] = useState(false)
  const id = useRef('')
  const [refresh, setRefresh] = useState(0)
  const onReadRef = useRef(onRead)
  useEffect(() => { onReadRef.current = onRead }, [onRead])
  const history = useRef({ items: [] as Comment[], has_more: false })
  const lastRead = useRef('')
  const log = useRef<HTMLDivElement>(null)
  const follow = useRef(true)

  function showPage(page: Page) {
    history.current = page
    setMessages(page.items)
    setOlder(page.has_more)
  }

  useEffect(() => {
    const element = log.current
    if (element && follow.current) element.scrollTop = element.scrollHeight
  }, [messages])

  useEffect(() => {
    if (busy) return
    const controller = new AbortController()
    let timer: number
    async function readLatest() {
      try {
        if (document.hidden) return
        const page = await portal<Page>(path, { signal: controller.signal })
        if (controller.signal.aborted) return
        const prior = history.current
        const first = page.items[0]
        const overlap = first ? prior.items.findIndex((item) => item.id === first.id) : -1
        showPage(overlap > 0 ? { items: [...prior.items.slice(0, overlap), ...page.items], has_more: prior.has_more } : page)
        setLoadError('')
        const latest = page.items.at(-1)
        if (latest && latest.id !== lastRead.current) {
          await portal(path + '/read', { data: { last_message: latest.id }, signal: controller.signal })
          if (!controller.signal.aborted) { lastRead.current = latest.id; onReadRef.current() }
        }
      } catch (error) {
        if (controller.signal.aborted) return
        if (error instanceof PortalError && [401, 403, 404].includes(error.status)) {
          showPage({ items: [], has_more: false })
          lastRead.current = ''
        }
        setLoadError((error as Error).message)
      } finally {
        if (!controller.signal.aborted) timer = window.setTimeout(readLatest, 5_000)
      }
    }
    void readLatest()
    return () => { controller.abort(); window.clearTimeout(timer) }
  }, [path, refresh, busy])

  async function readEarlier() {
    setBusy(true); setError('')
    try {
      const prior = history.current.items
      const page = await portal<Page>(path + '?page_offset=' + prior.length)
      const olderItems = page.items.filter((item) => !prior.some((previous) => previous.id === item.id))
      follow.current = false
      showPage({ items: [...olderItems, ...prior], has_more: page.has_more })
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
      follow.current = true
      setMessage('')
      setAttachment('')
      id.current = ''
    } catch (error) {
      setError((error as Error).message)
    } finally {
      setBusy(false)
    }
  }

  return <div className="space-y-4 p-5">
    <div className="flex flex-wrap items-start justify-between gap-2">
      <div className="space-y-2 text-xs">
        <p className="font-medium">Client directors, Accounting & Finance Team, and {conversation.firm_name}</p>
        {!!conversation.participants?.length && <details>
          <summary className="cursor-pointer text-[#5d5d57]">{conversation.participants.length} participants</summary>
          <ul className="mt-2 space-y-1">{conversation.participants.map((person) => {
            const team = person.side === 'firm' ? conversation.firm_name : roleNames.client_owner
            return <li key={person.side + person.id}>{person.mine ? 'You' : person.name || team}
              {(person.mine || person.name) && <span className="text-[#777770]"> · {team}</span>}</li>
          })}</ul>
        </details>}
      </div>
      <button className={secondary} disabled={busy} onClick={() => setRefresh((value) => value + 1)}>Refresh messages</button>
    </div>
    {older && <button className={secondary} disabled={busy} onClick={() => void readEarlier()}>Load earlier messages</button>}
    {!messages && !loadError && <Empty>Loading messages…</Empty>}
    <Feedback>{loadError}</Feedback>
    {messages?.length === 0 && !loadError && <div className="flex items-center gap-2 text-xs text-[#777770]"><MessageSquare size={16} /> No messages yet.</div>}
    <div ref={log} role="log" aria-label="Group messages" aria-relevant="additions" className="max-h-[55vh] space-y-3 overflow-y-auto"
      onScroll={(event) => { const element = event.currentTarget; follow.current = element.scrollHeight - element.scrollTop - element.clientHeight < 48 }}>
    {messages?.map((item) => {
      const attached = item.attachment && documents.find((doc) => doc.document_id === item.attachment?.document_id)
      const team = item.author_side === 'firm' ? conversation.firm_name : roleNames.client_owner
      return <article key={item.id} className={'max-w-[85%] rounded-xl p-3 text-xs ' + (item.mine ? 'ml-auto bg-[#eaf6e7]' : 'bg-[#f3f7f1]')}>
      <p className="text-[11px] font-semibold text-[#356d2f]">{item.mine ? 'You' : item.author_name ? item.author_name + ' · ' + team : team}</p>
      <p className="mt-1 whitespace-pre-wrap break-words">{item.message}</p>
      {attached && <button className={secondary + ' mt-2 max-w-full'} onClick={() => onDocument(attached, item.attachment?.version_id)}>
        <Paperclip size={14} /><span className="truncate">{item.attachment?.filename ?? attached.filename}</span>
      </button>}
      <p className="mt-2 text-[10px] text-[#777770]">{formatTime(item.created_at)}</p>
    </article>
    })}</div>
    <form className="space-y-2 border-t border-[#eeeeea] pt-3" onSubmit={send}><p className="text-xs font-medium">Everyone in this group can read your message.</p>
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
