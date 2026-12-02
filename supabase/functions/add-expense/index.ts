// @ts-nocheck
import { createClient } from 'https://esm.sh/@supabase/supabase-js@2'

// El atajo del iPhone: anota un gasto al pagar. La clave vive en los secretos
// de Supabase (SHORTCUT_KEY), no en el código.
const SHORTCUT_KEY = Deno.env.get('SHORTCUT_KEY') ?? ''
const USER_ID = Deno.env.get('SHORTCUT_USER_ID') ?? 'c4e734ed-ffce-41bb-befd-4b9092a7ad51'

const cors = {
  'Access-Control-Allow-Origin': '*',
  'Access-Control-Allow-Headers': 'authorization, x-client-info, apikey, content-type, x-shortcut-key',
  'Access-Control-Allow-Methods': 'POST, OPTIONS',
}

const json = (status: number, body: unknown) =>
  new Response(JSON.stringify(body), { status, headers: { ...cors, 'Content-Type': 'application/json' } })

const plain = (s: string) =>
  s.normalize('NFD').replace(/[\u0300-\u036f]/g, '').toLowerCase().replace(/[^a-z0-9]+/g, ' ').trim()

/**
 * "12,50", "€12.50", "1.234,56" o un número. Igual que la app: con un solo
 * tipo de separador, tres cifras después del último son miles ("1.500" y
 * "1,500" son mil quinientos); una o dos, decimales ("8,5", "8.50").
 */
function parseAmount(raw: unknown): number {
  if (typeof raw === 'number') return raw
  if (typeof raw !== 'string') return NaN
  let t = raw.replace(/[^\d.,-]/g, '')
  const last = Math.max(t.lastIndexOf(','), t.lastIndexOf('.'))
  if (last >= 0) {
    const decimals = t.length - last - 1
    const mixed = t.includes(',') && t.includes('.')
    if (!mixed && decimals === 3) {
      t = t.replace(/[.,]/g, '')
    } else {
      // El último separador es el decimal; los anteriores, miles.
      t = t.slice(0, last).replace(/[.,]/g, '') + '.' + t.slice(last + 1)
    }
  }
  return Math.abs(parseFloat(t))
}

/** YYYY-MM-DD de lo que mande Atajos: ISO, "30/11/2026", o nada (hoy). */
function parseDate(raw: unknown, tz: string): string | null {
  const today = () => new Intl.DateTimeFormat('en-CA', { timeZone: tz }).format(new Date())
  if (raw == null || raw === '') return today()
  if (typeof raw !== 'string') return null
  const t = raw.trim()
  let m = t.match(/^(\d{4})-(\d{2})-(\d{2})/)
  if (m) return `${m[1]}-${m[2]}-${m[3]}`
  m = t.match(/^(\d{1,2})[\/.-](\d{1,2})[\/.-](\d{2,4})/)
  if (m) {
    const y = m[3].length === 2 ? `20${m[3]}` : m[3]
    return `${y}-${m[2].padStart(2, '0')}-${m[1].padStart(2, '0')}`
  }
  return null
}

/** El banco cuyo nombre coincide con lo que mandó el atajo (la tarjeta, por ejemplo). */
function matchAccount(accounts: any[], hint: unknown): string | undefined {
  if (typeof hint !== 'string' || !hint.trim() || !Array.isArray(accounts)) return undefined
  const h = plain(hint)
  const named = accounts.filter(a => a && typeof a.name === 'string' && a.id)
  const exact = named.find(a => plain(a.name) === h)
  if (exact) return exact.id
  // El nombre más largo primero: "Revolut Business" antes que "Revolut".
  const byLength = [...named].sort((a, b) => b.name.length - a.name.length)
  return byLength.find(a => h.includes(plain(a.name)) || plain(a.name).includes(h))?.id
}

Deno.serve(async (req: Request) => {
  if (req.method === 'OPTIONS') return new Response('ok', { headers: cors })
  if (req.method !== 'POST') return json(405, { error: 'Method not allowed' })

  try {
    const body = await req.json()

    // ── Quién llama: la clave del atajo, o una sesión de la app ────────────
    const authHeader = req.headers.get('Authorization') ?? ''
    const sent = body.token ?? req.headers.get('x-shortcut-key') ?? ''
    let userId = USER_ID
    let ok = SHORTCUT_KEY !== '' && sent === SHORTCUT_KEY

    if (!ok && authHeader.startsWith('Bearer ')) {
      const caller = createClient(Deno.env.get('SUPABASE_URL')!, Deno.env.get('SUPABASE_ANON_KEY')!, {
        global: { headers: { Authorization: authHeader } },
      })
      const { data: { user }, error } = await caller.auth.getUser()
      if (!error && user) { userId = user.id; ok = true }
    }
    if (!ok) return json(401, { error: 'Unauthorized' })

    // ── Lo que mandó ────────────────────────────────────────────────────────
    const amount = parseAmount(body.amount)
    const date = parseDate(body.date, typeof body.tz === 'string' ? body.tz : 'Europe/Madrid')
    const category = typeof body.category === 'string' && body.category.trim() ? body.category.trim() : '📦 Otros'
    const note = typeof body.note === 'string' && body.note.trim() ? body.note.trim() : undefined

    const errors: string[] = []
    if (isNaN(amount) || amount <= 0 || amount > 1_000_000) errors.push('amount must be a positive number')
    if (!date) errors.push('date must be YYYY-MM-DD')
    if (errors.length) return json(400, { error: 'Validation failed', details: errors })
    // Para probar el atajo sin anotar nada.
    if (body.dryRun === true) return json(200, { success: true, dryRun: true, amount, date, category })

    const supabase = createClient(Deno.env.get('SUPABASE_URL')!, Deno.env.get('SUPABASE_SERVICE_ROLE_KEY')!)
    const { data: row, error: readError } = await supabase
      .from('user_data').select('finances_data').eq('id', userId).single()
    if (readError && readError.code !== 'PGRST116') return json(500, { error: 'Database error', details: readError.message })

    const finances = row?.finances_data ?? {}
    const account = matchAccount(finances.config?.accounts, body.account ?? body.card ?? body.bank)

    const expense = {
      id: crypto.randomUUID(),
      date,
      amount: Math.round(amount * 100) / 100,
      category,
      ...(note ? { note } : {}),
      ...(account ? { account } : {}),
    }

    const { error: writeError } = await supabase.from('user_data').upsert({
      id: userId,
      finances_data: { ...finances, realExpenses: [...(finances.realExpenses ?? []), expense] },
      updated_at: new Date().toISOString(),
    })
    if (writeError) return json(500, { error: 'Database error', details: writeError.message })

    const bank = account ? finances.config.accounts.find((a: any) => a.id === account)?.name : undefined
    return json(200, {
      success: true,
      expense,
      message: `${expense.amount} guardado en ${category}${bank ? ` · ${bank}` : ''}`,
    })
  } catch (err) {
    return json(500, { error: 'Internal error', details: String(err) })
  }
})
