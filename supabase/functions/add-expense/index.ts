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

// ── Moneda ──────────────────────────────────────────────────────────────────
// Un pago en pesos llega como "17.000": sin convertir, se anotaba como euros.

const CODES = ['EUR', 'USD', 'ARS', 'BRL', 'MXN', 'CLP', 'COP', 'UYU', 'PEN', 'PYG', 'BOB', 'GBP', 'CHF']
/** La moneda del país donde está el dispositivo, por su zona horaria. */
const ZONES: [RegExp, string][] = [
  [/^America\/(Argentina\/|Buenos_Aires|Cordoba|Jujuy|Mendoza|Catamarca|Rosario)/, 'ARS'],
  [/^America\/(Sao_Paulo|Bahia|Fortaleza|Recife|Manaus|Belem|Cuiaba|Campo_Grande|Maceio|Araguaina|Porto_Velho|Boa_Vista|Rio_Branco|Noronha|Santarem)/, 'BRL'],
  [/^America\/(Mexico_City|Cancun|Monterrey|Merida|Tijuana|Chihuahua|Mazatlan|Hermosillo|Bahia_Banderas|Matamoros|Ojinaga|Ciudad_Juarez)/, 'MXN'],
  [/^America\/(Santiago|Punta_Arenas)/, 'CLP'],
  [/^America\/Bogota/, 'COP'],
  [/^America\/Montevideo/, 'UYU'],
  [/^America\/Lima/, 'PEN'],
  [/^America\/Asuncion/, 'PYG'],
  [/^America\/La_Paz/, 'BOB'],
  [/^America\/(New_York|Chicago|Denver|Los_Angeles|Phoenix|Anchorage|Detroit|Boise)|^Pacific\/Honolulu/, 'USD'],
  [/^Europe\/London/, 'GBP'],
  [/^Europe\/Zurich/, 'CHF'],
  [/^Europe\/|^Atlantic\/(Canary|Madeira|Azores)/, 'EUR'],
]
export const zoneCurrency = (tz: unknown): string | undefined =>
  typeof tz === 'string' ? ZONES.find(([re]) => re.test(tz))?.[1] : undefined

/**
 * En qué moneda viene el monto. Manda lo explícito: el campo `currency`, o el
 * código o símbolo pegado al monto ("ARS 17.000", "€12,50", "US$ 20"). Un "$"
 * solo, o un número sin nada, es la moneda del país donde estás.
 */
export function detectCurrency(rawAmount: unknown, explicit: unknown, tz: unknown, base: string): string {
  if (typeof explicit === 'string') {
    const c = explicit.trim().toUpperCase()
    if (CODES.includes(c)) return c
    if (c === '€') return 'EUR'
  }
  const local = zoneCurrency(tz) ?? base
  if (typeof rawAmount === 'string') {
    const t = rawAmount.toUpperCase()
    const code = CODES.find(c => t.includes(c))
    if (code) return code
    if (t.includes('€')) return 'EUR'
    if (t.includes('US$') || t.includes('U$S')) return 'USD'
    if (t.includes('R$')) return 'BRL'
    if (t.includes('£')) return 'GBP'
    // "$" es peso o dólar según dónde estés.
    if (t.includes('$')) return ['ARS', 'MXN', 'CLP', 'COP', 'UYU'].includes(local) ? local : 'USD'
  }
  return local
}

/** Cuántas unidades de `from` hacen una de `base`, al cambio de hoy. */
async function rate(from: string, base: string): Promise<number | null> {
  const sources = [
    async () => (await (await fetch(`https://open.er-api.com/v6/latest/${base}`)).json())?.rates?.[from],
    async () => (await (await fetch(
      `https://cdn.jsdelivr.net/npm/@fawazahmed0/currency-api@latest/v1/currencies/${base.toLowerCase()}.json`,
    )).json())?.[base.toLowerCase()]?.[from.toLowerCase()],
  ]
  for (const source of sources) {
    try {
      const r = await source()
      if (typeof r === 'number' && r > 0) return r
    } catch (_) { /* la siguiente */ }
  }
  return null
}

const money = (n: number, code: string) =>
  `${code} ${new Intl.NumberFormat('es-ES', { maximumFractionDigits: 2 }).format(n)}`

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

    const supabase = createClient(Deno.env.get('SUPABASE_URL')!, Deno.env.get('SUPABASE_SERVICE_ROLE_KEY')!)
    const { data: row, error: readError } = await supabase
      .from('user_data').select('finances_data,tz').eq('id', userId).single()
    if (readError && readError.code !== 'PGRST116') return json(500, { error: 'Database error', details: readError.message })

    const finances = row?.finances_data ?? {}
    const base = typeof finances.config?.currency === 'string' && finances.config.currency.length === 3
      ? finances.config.currency.toUpperCase() : 'EUR'
    const existing: any[] = finances.realExpenses ?? []
    const known = new Set(existing.map(e => e?.id).filter(Boolean))

    /**
     * Un gasto de lo que mandó el atajo. Con `id` (uno por pago, lo arma el
     * atajo) un reintento no lo duplica: si ese id ya está, no se anota otra vez.
     */
    async function build(b: any): Promise<{ expense?: any; duplicate?: boolean; error?: string; original?: string }> {
      const id = typeof b.id === 'string' && /^[\w.:-]{6,80}$/.test(b.id.trim()) ? `sc-${b.id.trim()}` : undefined
      if (id && known.has(id)) return { duplicate: true, expense: existing.find(e => e?.id === id) }

      const amount = parseAmount(b.amount)
      const date = parseDate(b.date, typeof b.tz === 'string' ? b.tz : 'Europe/Madrid')
      const category = typeof b.category === 'string' && b.category.trim() ? b.category.trim() : '📦 Otros'
      const note = typeof b.note === 'string' && b.note.trim() ? b.note.trim() : undefined
      if (isNaN(amount) || amount <= 0 || amount > 1_000_000_000) return { error: 'amount must be a positive number' }
      if (!date) return { error: 'date must be YYYY-MM-DD' }

      const currency = detectCurrency(b.amount, b.currency, b.tz ?? row?.tz, base)
      let converted = amount
      let original: string | undefined
      if (currency !== base) {
        const r = await rate(currency, base)
        // Sin cambio no se anota: un monto en otra moneda descuadra todo el mes.
        if (!r) return { error: `No pude convertir de ${currency} a ${base}` }
        converted = amount / r
        original = money(amount, currency)
      }
      if (converted > 1_000_000) return { error: 'amount too large' }
      const noteFull = [note, original].filter(Boolean).join(' · ') || undefined
      const account = matchAccount(finances.config?.accounts, b.account ?? b.card ?? b.bank)
      const expense = {
        id: id ?? crypto.randomUUID(),
        date,
        amount: Math.round(converted * 100) / 100,
        category,
        ...(noteFull ? { note: noteFull } : {}),
        ...(account ? { account } : {}),
      }
      if (id) known.add(id)
      return { expense, original }
    }

    // Gastos que quedaron sin enviar en un intento anterior: una línea JSON cada uno.
    const pending: any[] = []
    if (typeof body.pending === 'string') {
      for (const line of body.pending.split(/\r?\n/)) {
        const t = line.trim()
        if (!t) continue
        try { const p = JSON.parse(t); if (p && typeof p === 'object') pending.push(p) } catch (_) { /* línea rota */ }
      }
    }

    const hasCurrent = body.amount != null && body.amount !== ''
    const current = hasCurrent ? await build(body) : undefined
    if (current?.error && !pending.length) {
      return json(current.error.startsWith('No pude') ? 502 : 400, { error: 'Validation failed', details: [current.error] })
    }

    // Para probar el atajo sin anotar nada.
    if (body.dryRun === true) {
      const e = current?.expense
      return json(200, { success: true, dryRun: true, amount: e?.amount, currency: base,
        ...(current?.original ? { original: current.original } : {}), date: e?.date, category: e?.category })
    }

    const fromPending = []
    for (const p of pending) fromPending.push(await build(p))
    const toAdd = [current, ...fromPending].filter(r => r?.expense && !r.duplicate).map(r => r!.expense)

    if (toAdd.length) {
      const { error: writeError } = await supabase.from('user_data').upsert({
        id: userId,
        finances_data: { ...finances, realExpenses: [...existing, ...toAdd] },
        updated_at: new Date().toISOString(),
      })
      if (writeError) return json(500, { error: 'Database error', details: writeError.message })
    }

    const recovered = fromPending.filter(r => r.expense && !r.duplicate).length
    const failed = fromPending.filter(r => r.error).length
    const e = current?.expense
    const bank = e?.account ? finances.config?.accounts?.find((a: any) => a.id === e.account)?.name : undefined
    const parts: string[] = []
    if (e) parts.push(`${current!.duplicate ? 'Ya estaba: ' : ''}${e.amount} ${base} en ${e.category}${current!.original ? ` (${current!.original})` : ''}${bank ? ` · ${bank}` : ''}`)
    if (current?.error) parts.push(`El de ahora no se anotó: ${current.error}`)
    if (recovered) parts.push(`+${recovered} pendiente${recovered > 1 ? 's' : ''} recuperado${recovered > 1 ? 's' : ''}`)
    if (failed) parts.push(`${failed} pendiente${failed > 1 ? 's' : ''} con error`)
    return json(200, {
      success: !current?.error,
      ...(e ? { expense: e } : {}),
      ...(current?.duplicate ? { duplicate: true } : {}),
      recovered,
      message: `✅ ${parts.join(' · ') || 'Nada que anotar'}`.replace(/^✅ El de ahora/, '❌ El de ahora'),
    })
  } catch (err) {
    return json(500, { error: 'Internal error', details: String(err) })
  }
})
