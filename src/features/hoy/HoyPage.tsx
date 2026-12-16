import { useCallback, useEffect, useMemo, useState } from 'react';
import { Check, Loader2, Wallet, Scale, BookOpen, LogIn } from 'lucide-react';
import { supabase } from '../../lib/supabase';
import { useAuth } from '../../context/AuthContext';
import { cn } from '../../utils/cn';

// Pantalla "Hoy" pensada para el celular: lo de todos los días en una columna.
// Lee directo de la nube y escribe por el conector (congruence-mcp), que relee
// el documento, cambia UNA cosa y lo guarda. Así nunca pisa lo que escribió la
// app nativa: ella mezcla entrada por entrada al bajar.

type Log = { date: string; completed?: boolean; value?: number; status?: string };
type Habit = {
    id: string; title: string; type?: 'boolean' | 'numeric'; goal?: number; unit?: string;
    archived?: boolean; source?: string; weeklyTarget?: number; logs?: Record<string, Log>;
};
type Bank = { id: string; name: string };
type Datos = { habits: Habit[]; categorias: string[]; bancos: Bank[]; ultimoPeso: { dia: string; kg: number } | null };

const FN_URL = `${import.meta.env.VITE_SUPABASE_URL}/functions/v1/congruence-mcp`;

/** El día de hábitos empieza a las 5 AM, igual que la app. */
function hoyHabitos(): string {
    const d = new Date(Date.now() - 5 * 3600_000);
    return `${d.getFullYear()}-${String(d.getMonth() + 1).padStart(2, '0')}-${String(d.getDate()).padStart(2, '0')}`;
}

function lunes(dia: string): Date {
    const d = new Date(dia + 'T12:00:00');
    d.setDate(d.getDate() - ((d.getDay() + 6) % 7));
    return d;
}
function claveDe(d: Date) {
    return `${d.getFullYear()}-${String(d.getMonth() + 1).padStart(2, '0')}-${String(d.getDate()).padStart(2, '0')}`;
}
function enSemana(h: Habit, dia: string) {
    const l = lunes(dia); let n = 0;
    for (let i = 0; i < 7; i++) { const d = new Date(l); d.setDate(l.getDate() + i); if (h.logs?.[claveDe(d)]?.completed) n++; }
    return n;
}

async function llamar(nombre: string, args: Record<string, unknown>) {
    const { data: { session } } = await supabase.auth.getSession();
    if (!session) throw new Error('Inicia sesión para anotar');
    const r = await fetch(FN_URL, {
        method: 'POST',
        headers: { 'Content-Type': 'application/json', Authorization: `Bearer ${session.access_token}` },
        body: JSON.stringify({ jsonrpc: '2.0', id: Date.now(), method: 'tools/call', params: { name: nombre, arguments: args } }),
    });
    if (r.status === 403) throw new Error('Esta cuenta no puede anotar');
    const j = await r.json();
    const res = j?.result;
    if (j?.error) throw new Error(j.error.message);
    if (res?.isError) throw new Error(res.content?.[0]?.text || 'No se pudo anotar');
    return res?.structuredContent ?? {};
}

async function cargar(): Promise<Datos> {
    const { data, error } = await supabase.from('user_data').select('habits_data, finances_data, stats_data').single();
    if (error) throw error;
    const f: any = data?.finances_data || {};
    const categorias = [...new Set([
        ...Object.keys(f.categoryBudgets || {}),
        ...(f.realExpenses || []).filter((g: any) => g.type !== 'income').map((g: any) => g.category),
    ].filter(Boolean))] as string[];
    const pesos = Object.entries((data?.stats_data as any)?.body?.weights || {})
        .filter(([, v]: any) => v && v.deleted !== true && typeof v.kg === 'number')
        .sort(([a], [b]) => (a < b ? 1 : -1));
    return {
        habits: ((data?.habits_data as any)?.habits || []).filter((h: Habit) => !h.archived),
        categorias: categorias.sort((a, b) => a.localeCompare(b, 'es')),
        bancos: (f.config?.accounts || []).map((b: any) => ({ id: b.id, name: b.name })),
        ultimoPeso: pesos[0] ? { dia: pesos[0][0], kg: (pesos[0][1] as any).kg } : null,
    };
}

const tarjeta = 'rounded-2xl border border-white/10 bg-white/[0.03] p-4';
const campo = 'w-full rounded-xl bg-black/40 border border-white/10 px-3 py-3 text-base text-white placeholder:text-white/30 focus:outline-none focus:border-white/30';
const boton = 'w-full rounded-xl bg-white text-black font-semibold py-3 text-base active:scale-[0.99] disabled:opacity-40';

export default function HoyPage() {
    const { user, loading: authLoading, signInWithGoogle } = useAuth();
    const [datos, setDatos] = useState<Datos | null>(null);
    const [error, setError] = useState<string | null>(null);
    const [aviso, setAviso] = useState<string | null>(null);
    const [ocupado, setOcupado] = useState<string | null>(null);
    const dia = hoyHabitos();

    const refrescar = useCallback(async () => {
        try { setDatos(await cargar()); setError(null); } catch (e) { setError((e as Error).message); }
    }, []);
    useEffect(() => { if (user) refrescar(); }, [user, refrescar]);
    useEffect(() => { if (!aviso) return; const t = setTimeout(() => setAviso(null), 2500); return () => clearTimeout(t); }, [aviso]);

    const accion = async (clave: string, nombre: string, args: Record<string, unknown>, ok: (r: any) => string) => {
        setOcupado(clave);
        try { const r = await llamar(nombre, args); setAviso(ok(r)); await refrescar(); return true; }
        catch (e) { setAviso((e as Error).message); return false; }
        finally { setOcupado(null); }
    };

    // ── Gasto ──
    const [monto, setMonto] = useState('');
    const [categoria, setCategoria] = useState('');
    const [banco, setBanco] = useState('');
    const [notaGasto, setNotaGasto] = useState('');
    useEffect(() => { // el último banco usado queda elegido
        if (!banco && datos?.bancos.length) setBanco(localStorage.getItem('hoy-banco') || datos.bancos[0].name);
    }, [datos, banco]);

    // ── Peso y nota ──
    const [kg, setKg] = useState('');
    const [nota, setNota] = useState('');

    const habitos = useMemo(() => (datos?.habits || []).filter(h => h.source !== 'diary'), [datos]);
    const estabilidad = useMemo(() => {
        let hechos = 0, aplican = 0;
        for (const h of datos?.habits || []) {
            const log = h.logs?.[dia];
            if (log?.status === 'rest' || log?.status === 'emergency') continue;
            if (h.weeklyTarget && !log?.completed && enSemana(h, dia) >= h.weeklyTarget) continue;
            aplican++; if (log?.completed) hechos++;
        }
        return aplican ? Math.round(hechos / aplican * 100) : 0;
    }, [datos, dia]);

    if (authLoading) return null;
    if (!user) {
        return (
            <div className="max-w-md mx-auto px-4 pt-16 text-center space-y-4">
                <h1 className="text-2xl font-semibold text-white">Hoy</h1>
                <p className="text-white/50">Inicia sesión para ver y anotar tu día.</p>
                <button className={boton} onClick={signInWithGoogle}><LogIn className="inline w-4 h-4 mr-2" />Entrar con Google</button>
            </div>
        );
    }

    const fecha = new Date(dia + 'T12:00:00').toLocaleDateString('es', { weekday: 'long', day: 'numeric', month: 'long' });

    return (
        <div className="max-w-md mx-auto px-4 pt-6 pb-32 space-y-4">
            <header className="flex items-end justify-between">
                <div>
                    <p className="text-white/40 text-sm capitalize">{fecha}</p>
                    <h1 className="text-2xl font-semibold text-white">Hoy</h1>
                </div>
                {datos && <p className="text-3xl font-semibold text-white tabular-nums">{estabilidad}%</p>}
            </header>

            {error && <p className="text-rose-400 text-sm">No pude leer tus datos: {error}</p>}
            {!datos && !error && <Loader2 className="w-5 h-5 animate-spin text-white/40 mx-auto" />}

            {datos && (
                <>
                    <section className={tarjeta}>
                        <h2 className="text-sm text-white/50 mb-2">Hábitos</h2>
                        <ul className="divide-y divide-white/5">
                            {habitos.map(h => {
                                const log = h.logs?.[dia];
                                const hecho = !!log?.completed;
                                const pausa = log?.status === 'rest' || log?.status === 'emergency';
                                const numerico = h.type === 'numeric';
                                return (
                                    <li key={h.id} className="flex items-center gap-3 py-3">
                                        <div className="flex-1 min-w-0">
                                            <p className={cn('text-base truncate', hecho ? 'text-white/40 line-through' : 'text-white')}>{h.title}</p>
                                            <p className="text-xs text-white/35">
                                                {pausa ? 'En pausa' : numerico ? `${log?.value ?? 0} / ${h.goal ?? 1} ${h.unit ?? ''}` : ''}
                                                {h.weeklyTarget ? ` ${enSemana(h, dia)}/${h.weeklyTarget} esta semana` : ''}
                                            </p>
                                        </div>
                                        {numerico ? (
                                            <input
                                                type="number" inputMode="decimal" defaultValue={log?.value ?? ''} placeholder="0"
                                                className="w-20 rounded-lg bg-black/40 border border-white/10 px-2 py-2 text-right text-white"
                                                onBlur={e => {
                                                    const v = parseFloat(e.target.value.replace(',', '.'));
                                                    if (!isNaN(v) && v !== (log?.value ?? undefined)) accion(h.id, 'marcar_habito', { id: h.id, habito: h.title, fecha: dia, valor: v }, () => `${h.title}: ${v}`);
                                                }}
                                            />
                                        ) : (
                                            <button
                                                aria-label={hecho ? `Desmarcar ${h.title}` : `Marcar ${h.title}`}
                                                disabled={ocupado === h.id}
                                                onClick={() => accion(h.id, 'marcar_habito', { id: h.id, habito: h.title, fecha: dia, hecho: !hecho }, () => hecho ? `${h.title}: pendiente` : `${h.title}: hecho`)}
                                                className={cn('w-11 h-11 shrink-0 rounded-full border flex items-center justify-center transition',
                                                    hecho ? 'bg-emerald-500 border-emerald-500 text-black' : 'border-white/20 text-transparent')}
                                            >
                                                {ocupado === h.id ? <Loader2 className="w-4 h-4 animate-spin text-white" /> : <Check className="w-5 h-5" />}
                                            </button>
                                        )}
                                    </li>
                                );
                            })}
                            {!habitos.length && <li className="py-3 text-white/40">No hay hábitos activos.</li>}
                        </ul>
                    </section>

                    <section className={cn(tarjeta, 'space-y-3')}>
                        <h2 className="text-sm text-white/50 flex items-center gap-2"><Wallet className="w-4 h-4" />Gasto</h2>
                        <input className={campo} type="number" inputMode="decimal" placeholder="Monto" value={monto} onChange={e => setMonto(e.target.value)} />
                        <select className={campo} value={categoria} onChange={e => setCategoria(e.target.value)}>
                            <option value="">Categoría (Otros)</option>
                            {datos.categorias.map(c => <option key={c} value={c}>{c}</option>)}
                        </select>
                        {datos.bancos.length > 0 && (
                            <select className={campo} value={banco} onChange={e => setBanco(e.target.value)}>
                                {datos.bancos.map(b => <option key={b.id} value={b.name}>{b.name}</option>)}
                            </select>
                        )}
                        <input className={campo} placeholder="Qué fue (opcional)" value={notaGasto} onChange={e => setNotaGasto(e.target.value)} />
                        <button
                            className={boton} disabled={!parseFloat(monto.replace(',', '.')) || ocupado === 'gasto'}
                            onClick={async () => {
                                const ok = await accion('gasto', 'anotar_gasto',
                                    { monto: parseFloat(monto.replace(',', '.')), categoria: categoria || undefined, banco: banco || undefined, nota: notaGasto || undefined },
                                    r => `Anotado ${r.anotado} en ${r.categoria}`);
                                if (ok) { setMonto(''); setNotaGasto(''); if (banco) localStorage.setItem('hoy-banco', banco); }
                            }}
                        >{ocupado === 'gasto' ? 'Anotando…' : 'Anotar gasto'}</button>
                    </section>

                    <section className={cn(tarjeta, 'space-y-3')}>
                        <h2 className="text-sm text-white/50 flex items-center gap-2"><Scale className="w-4 h-4" />Peso
                            {datos.ultimoPeso && <span className="ml-auto text-white/35">Último: {datos.ultimoPeso.kg} kg ({datos.ultimoPeso.dia.slice(5)})</span>}
                        </h2>
                        <div className="flex gap-2">
                            <input className={campo} type="number" inputMode="decimal" step="0.1" placeholder="kg" value={kg} onChange={e => setKg(e.target.value)} />
                            <button
                                className={cn(boton, 'w-auto px-5')} disabled={!parseFloat(kg.replace(',', '.')) || ocupado === 'peso'}
                                onClick={async () => { if (await accion('peso', 'anotar_peso', { kg: parseFloat(kg.replace(',', '.')) }, r => `Peso: ${r.anotado_kg} kg`)) setKg(''); }}
                            >Anotar</button>
                        </div>
                    </section>

                    <section className={cn(tarjeta, 'space-y-3')}>
                        <h2 className="text-sm text-white/50 flex items-center gap-2"><BookOpen className="w-4 h-4" />Diario</h2>
                        <textarea className={cn(campo, 'min-h-[120px]')} placeholder="¿Qué tienes en la cabeza?" value={nota} onChange={e => setNota(e.target.value)} />
                        <button
                            className={boton} disabled={!nota.trim() || ocupado === 'nota'}
                            onClick={async () => { if (await accion('nota', 'escribir_nota', { texto: nota }, () => 'Nota guardada')) setNota(''); }}
                        >{ocupado === 'nota' ? 'Guardando…' : 'Guardar nota'}</button>
                    </section>
                </>
            )}

            {aviso && (
                <div className="fixed left-1/2 -translate-x-1/2 bottom-24 z-50 rounded-full bg-white text-black px-4 py-2 text-sm shadow-lg">{aviso}</div>
            )}
        </div>
    );
}
