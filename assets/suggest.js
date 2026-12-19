// The form "Neuigkeit vorschlagen": it is sent to the Worker of the editor (/api, the same address: a Pages Function passes it on) as the signed-in person.
// The sign-in service is asked who is there (the cookie goes along): without a person the button reads "Anmelden", and what was typed stays in this
// browser until the person is back. What was sent becomes a submission (a Fassung) that the editors look at; nothing is public before they accept it.
(() => {
  const form = document.querySelector('form.suggest')
  if (!form) return
  const id = form.dataset.id
  const DRAFT = 'suggest-news-draft'
  const send = form.querySelector('.send .button')
  const problem = form.querySelector('.problem')
  const nav = document.querySelector('.account')
  const back = encodeURIComponent(location.href)
  let me = null

  const grow = (area) => {
    area.style.height = 'auto'
    area.style.height = `${area.scrollHeight}px`
  }
  form.querySelectorAll('textarea.grow').forEach((area) => {
    area.addEventListener('input', () => grow(area))
    // Return ends the text of a title (one line) like everywhere: it sends.
    if (area.name === 'title') area.addEventListener('keydown', (event) => { if (event.key === 'Enter') { event.preventDefault(); form.requestSubmit() } })
  })

  // --- what is typed stays until it is sent ---
  const read = () => ({ title: form.title.value, text: form.text.value })
  const store = () => { try { localStorage.setItem(DRAFT, JSON.stringify(read())) } catch {} }
  try {
    const draft = JSON.parse(localStorage.getItem(DRAFT))
    if (draft) for (const name of ['title', 'text']) form[name].value = draft[name] ?? ''
  } catch {}
  form.querySelectorAll('textarea.grow').forEach(grow)
  form.addEventListener('input', store)

  const say = (text) => {
    problem.textContent = text
    problem.hidden = !text
  }

  // --- who is there ---
  fetch(`${id}/session`, { credentials: 'include' })
    .then((response) => (response.ok ? response.json() : null))
    .catch(() => null)
    .then((person) => {
      me = person
      if (!me) {
        send.textContent = 'Anmelden'
        return
      }
      if (!nav) return
      const out = Object.assign(document.createElement('button'), { textContent: 'Abmelden', type: 'button' })
      out.addEventListener('click', () => fetch(`${id}/logout`, { method: 'POST', credentials: 'include' }).finally(() => location.reload()))
      nav.replaceChildren(out)
    })

  // --- sending ---
  const body = () => {
    const values = read()
    return { title: values.title.trim().replace(/\s+/g, ' '), text: values.text }
  }
  const invalid = (field, text) => {
    field.setAttribute('aria-invalid', 'true')
    field.addEventListener('input', () => field.removeAttribute('aria-invalid'), { once: true })
    field.focus()
    say(text)
  }

  const call = async (retried = false) => {
    const response = await fetch('/api/suggestions/news', { method: 'POST', credentials: 'same-origin', headers: { 'content-type': 'application/json' }, body: JSON.stringify(body()) })
    // A token that has run out is renewed once by the service, then the call is repeated.
    if (response.status === 401 && !retried && (await fetch(`${id}/session`, { credentials: 'include' }).then((r) => r.ok).catch(() => false))) return call(true)
    const data = await response.json().catch(() => null)
    if (!response.ok) throw Object.assign(new Error(data?.error || `Fehler ${response.status}`), { status: response.status })
    return data
  }

  form.addEventListener('submit', async (event) => {
    event.preventDefault()
    say('')
    if (!me) {
      store()
      location.href = `${id}/?return=${back}`
      return
    }
    const data = body()
    if (!data.title) return invalid(form.title, 'Der Titel fehlt.')
    if (!data.text.trim()) return invalid(form.text, 'Der Text fehlt.')
    send.disabled = true
    send.setAttribute('aria-busy', 'true')
    try {
      await call()
      try { localStorage.removeItem(DRAFT) } catch {}
      // like a flash message: the page /ok/ shows it once and knows nothing about what was sent
      try { sessionStorage.setItem('flash', JSON.stringify({ title: 'Vielen Dank!', text: 'Deine Neuigkeit wird geprüft und baldmöglichst veröffentlicht.' })) } catch {}
      location.assign('/ok/')
      return
    } catch (error) {
      say(error.message)
      send.disabled = false
      send.removeAttribute('aria-busy')
    }
  })
})()
